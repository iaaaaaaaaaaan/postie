require "test_helper"

class DeletableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source, @destination, @person = sources(:github), destinations(:deploys), users(:one)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    Current.session = @person.sessions.create!
  end

  test "a deleted source is in no list at once, works until its time is over, and then goes with all that came in" do
    @source.delete_later
    assert_equal [ sources(:shop) ], Source.staying.to_a
    assert_empty Connection.staying
    assert_equal @source, Source.at(@source.token).first

    travel 29.seconds
    @source.receive(Webhook.new(body: "{}"))
    assert_equal 1, Delivery.count
    Deletable.finish_deletions
    assert Source.exists?(@source.id)

    travel 2.seconds
    assert_nil Source.at(@source.token).first
    Deletable.finish_deletions
    assert_equal [ [ sources(:shop) ], 0, 0, 0 ], [ Source.all.to_a, Connection.count, Delivery.count, @source.events.count ]
    assert Destination.exists?(@destination.id)
  end

  test "the log says once who deleted a source, and what went with it" do
    @source.delete_later
    travel 31.seconds
    assert_no_difference(-> { Change.count }) { Current.set(session: nil) { Deletable.finish_deletions } }

    deletion = Change.last
    assert_equal [ "deleted the source", "one@example.com" ], [ deletion.did, deletion.actor_name ]
    assert_equal [ "Connections", "github to deploys" ], deletion.aspects.last.then { [ it.label, it.was.text ] }
    assert_includes Change.at(@destination.change_place), deletion
  end

  test "a deletion that is undone deletes nothing, and can be made again" do
    [ @source, @destination, @connection ].each do |thing|
      thing.delete_later
      deletion = Change.last

      assert_nil Change::Undo.new(deletion, by: users(:two)).run
      assert_equal [ deletion, "undid “Deleted by one@example.com” on" ], Change.last.then { [ it.undoes, it.did ] }

      travel 1.minute
      Deletable.finish_deletions
      assert_includes thing.class.staying, thing

      assert_difference(-> { Change.count }) { thing.reload.delete_later }
      assert_equal "It is undone already.", Change::Undo.new(deletion.reload, by: @person).run
      assert_nil Change::Undo.new(thing.deletion, by: @person).run
    end
  end

  test "a rule that came later does not keep a destination from coming back" do
    @destination.webhook_url = "https://example.com/not-slack"
    @destination.save!(validate: false)
    @destination.delete_later

    assert_nil Change::Undo.new(@destination.deletion, by: @person).run
    assert_includes Destination.staying, @destination
  end

  test "when the time is over, a connection cannot move away from a destination that goes, and sends nothing more" do
    event = @source.receive(@source.sample(@source.sender))
    elsewhere = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    @destination.delete_later
    assert_equal event.deliveries.to_a, Delivery.waiting.to_a

    travel 31.seconds
    connection = Connection.find(@connection.id)
    assert_not connection.update(destination: elsewhere)
    assert_equal [ "This connection is deleted." ], connection.errors.full_messages
    assert_empty Delivery.waiting
    assert_empty @source.receive(Webhook.new(body: "{}")).deliveries

    Delivery.delete_all # As the first batches do, while the connection is still there.
    assert_equal :connection_deleted, Event.find(event.id).undelivered_state
    assert_equal 0, Event.find(event.id).release
  end

  test "a webhook goes to a deleted connection too, and what a person presses for only to what stays" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    stays = Connection.create!(source: @source, destination: alerts, transform: sending("A push"))
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(body: "{}"))
    @source.update!(signature_check: nil)
    @connection.delete_later

    webhook = @source.receive(Webhook.new(body: "{}"))
    assert_equal [ @connection, stays ], webhook.deliveries.map(&:connection)

    sample = @source.receive(@source.sample(@source.sender))
    pasted = @source.paste("{}", by: @person)
    @source.let_in_refused_requests
    [ sample, pasted, Event.last ].each { |event| assert_equal [ stays ], event.deliveries.map(&:connection) }
    assert Event.last.let_in?
  end

  test "a large message whose turn comes after the end does not go" do
    delivery = @source.receive(@source.sample(@source.sender)).deliveries.sole
    @connection.delete_later
    waits_for_turn = -> { travel 31.seconds }
    delivery.define_singleton_method(:in_large_turn) do |&message|
      waits_for_turn.call
      message.call
    end

    assert_nil delivery.deliver
  end

  test "each page and each press finds a source, a destination or a connection among those that stay" do
    code = Rails.root.glob("app/controllers/**/*.rb").flat_map(&:readlines)

    assert_empty code.grep(/\b(Source|Destination|Connection)\.(find|where|all|by_name|exists\?|first|last)\b/)
  end

  test "what waits at another destination, or for another connection, stays" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    beside = Connection.create!(source: @source, destination: alerts, transform: sending("A push"))
    from_shop = Connection.create!(source: sources(:shop), destination: @destination, transform: sending("An order"))
    @source.receive(@source.sample(@source.sender))
    sources(:shop).receive(sources(:shop).sample(Source::Kind.find("generic")))
    @connection.delete_later

    travel 31.seconds
    Deletable.finish_deletions
    assert_equal [ beside, from_shop ], Delivery.waiting.order(:id).map(&:connection)
  end

  test "a second press gives no more time" do
    @source.delete_later
    at = @source.deletes_at
    travel 10.seconds

    assert_no_difference(-> { Change.count }) { Source.find(@source.id).delete_later }
    assert_equal at, @source.reload.deletes_at
  end

  test "a run leaves a deletion that another one is at, and goes on with it when that one ends" do
    @source.delete_later
    travel 31.seconds

    Deletable.send(:one_run_at_a_time) do
      Deletable.finish_deletions
      assert Source.exists?(@source.id)
    end
    Deletable.finish_deletions
    assert_not Source.exists?(@source.id)
  end

  test "nothing new connects to what is deleted" do
    @source.delete_later
    connection = Connection.new(source: @source, destination: @destination, transform: sending("A push"))

    assert_not connection.save
    assert_equal [ "Source is deleted." ], connection.errors.full_messages
  end

  test "an undo does not move a connection back to what is deleted" do
    @connection.update!(source: sources(:shop))
    moved = Change.last
    @source.delete_later

    assert_equal "github is deleted.", Change::Undo.new(moved, by: @person).run
  end
end
