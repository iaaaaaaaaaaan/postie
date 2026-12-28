require "test_helper"

class Change::UndoableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source, @destination = sources(:github), destinations(:deploys)
    @alerts = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    @mina = User.create!(email_address: "mina@example.com")
  end

  test "an undo puts the old values back, once, and is a change of its own" do
    {
      @source => { name: "GitHub main" },
      sources(:shop) => { kind: "sns", name: "Amazon SNS" },
      @destination => { name: "releases" },
      @connection => { source: sources(:shop), destination: @alerts },
      @mina => { deactivated_at: Time.current }
    }.each do |thing, changes|
      before = thing.reload.attributes.except("updated_at")
      thing.update!(changes)
      made = Change.last

      assert_predicate made, :undoable?
      assert_difference(-> { Change.count }) { assert made.undo }
      assert_equal before, thing.reload.attributes.except("updated_at")
      assert_refused made, "It changed again since."
    end
  end

  test "an undo of a pause sends what waited, and says how much that is" do
    @connection.pause
    pause = Change.last
    held = receive
    held.update_columns(next_attempt_at: 1.hour.ago, give_up_at: 1.minute.from_now)

    assert_equal 1, pause.sent_by_undo
    assert pause.undo
    assert_not_predicate @connection.reload, :paused?
    assert_operator held.reload.give_up_at, :>, 2.days.from_now
    assert_enqueued_with job: LineJob, args: [ @destination.id, @destination.reload.next_turn_at.floor(6) ]

    resumption = Change.last
    assert_equal 0, resumption.sent_by_undo
    assert resumption.undo
    assert_predicate @connection.reload, :paused?
  end

  test "an undo of a move takes along what waits, and says how much of it goes out" do
    @alerts.update!(health: "down", failing_since: 1.hour.ago)
    @connection.update!(destination: @alerts)
    move = Change.last
    delivery = receive
    assert_equal 1, move.sent_by_undo

    @destination.update!(health: "down", failing_since: 1.hour.ago)
    assert_equal 0, move.sent_by_undo, "It would wait there too."
    assert move.undo
    assert_equal @destination, Delivery.find(delivery.id).target
  end

  test "a pause can be undone though the message no longer runs" do
    @connection.pause
    @connection.update_columns(transform: { "steps" => [ { "type" => "gone" } ] })

    assert Change.last.undo
  end

  test "a deletion can be undone for 30 seconds, and what was restored is never deleted by an undo" do
    @source.delete_later
    deletion = Change.last
    travel 29.seconds
    assert_predicate deletion, :undoable?
    assert deletion.undo

    restoration = Change.last
    assert_not_predicate restoration, :undoable?
    [ deletion, restoration ].each { |change| assert_refused change, "It changed again since." }

    @source.reload.delete_later
    assert_refused deletion, "It is too late. github is deleted."
    assert_refused restoration, "github is deleted."
    travel 31.seconds
    assert_refused Change.last, "It is too late. github is deleted."
  end

  test "a rule that came later does not keep a destination from coming back" do
    @destination.webhook_url = "https://example.com/not-slack"
    @destination.save!(validate: false)
    @destination.delete_later

    assert Change.last.undo
    assert_includes Destination.staying, @destination
  end

  test "a change of what the log does not keep has no undo" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")

    [
      -> { Source.create!(name: "new") },
      -> { @source.replace_token },
      -> { @source.update!(name: "GitHub main", signature_check: "github") },
      -> { @connection.update!(destination: http, transform: Transform.starter("http")) },
      -> { http.update!(url: "https://api.example.com/in", name: "orders in") },
      -> { @mina.update!(email_address: "mina.park@example.com") }
    ].each do |change|
      change.call

      assert_not_predicate Change.last, :undoable?
      assert_refused Change.last, "It changed again since."
    end
  end

  test "an undo does not throw away what somebody changed later" do
    @source.update!(name: "a")
    first = Change.last
    @source.update!(name: "b")
    assert_not_predicate first, :undoable?
    assert_not first.undo
    assert_equal [ "It changed again since.", "b" ], [ *first.errors.full_messages, @source.reload.name ]

    @source.update!(signature_check: "github")
    @source.update!(name: "a")
    assert first.undo
    assert_equal [ "github", "github" ], @source.reload.values_at(:name, :signature_check)
  end

  test "an undo keeps the rules of a save, and the button shows only where they allow it" do
    known = Source.create!(name: "SNS").tap { |source| source.update_columns(kind: nil) }
    known.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "Notification" }, body: "{}"))
    recognition = Change.last

    @connection.update!(destination: @alerts)
    move = Change.last
    @destination.delete_later

    { recognition => "Kind can't be blank", move => "deploys is deleted." }.each do |change, why|
      assert_not_predicate change, :undoable?
      assert_refused change, why
    end

    @destination.destroy!
    assert_not_predicate move, :undoable?
    assert_refused move, "deploys is deleted."
    @connection.delete_later
    assert_refused move, "github to alerts is deleted."
  end

  test "an undo asks who may change the access of a person" do
    @mina.deactivate
    @mina.reactivate
    Current.session = @mina.sessions.create!

    without_sso { assert_refused Change.last, "You cannot deactivate yourself." }
    assert_not_predicate @mina.reload, :deactivated_at?
  end

  private
    # As a press does, which knows only the change.
    def assert_refused(change, why)
      change = Change.find(change.id)

      assert_no_difference -> { Change.count } do
        assert_not change.undo
      end
      assert_equal [ why ], change.errors.full_messages
    end

    def receive
      @source.events.create!(headers: {}, body: "{}").deliveries.sole
    end
end
