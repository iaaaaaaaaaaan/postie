require "test_helper"
require "test_helpers/delivery_test_helper"

class FirstRunTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    [ Event, Source ].each(&:delete_all)
  end

  test "the step is what is still missing" do
    assert_equal :source, step

    source = Source.create!(name: "GitHub", kind: "github")
    assert_equal :event, step

    event = receive_event(source)
    assert_equal :place, step

    connection = connect(source)
    assert_equal :message, step

    delivery = event.deliveries.create!(connection:)
    assert_equal :message, step

    delivery.update!(status: :delivered, delivered_at: Time.current)
    assert_equal :done, step

    travel_to(FirstRun::NEWS.from_now + 1.second) { assert_equal :over, step }
  end

  test "what is about to be deleted is not there for the first run, and is back once a person takes that back" do
    source = Source.create!(name: "GitHub", kind: "github")
    receive_event(source)
    connection = connect(source)
    assert_equal :message, step

    { connection => :place, connection.destination => :place, source => :source }.each do |thing, before_it|
      thing.delete_later
      assert_equal before_it, step, thing.name
      assert_nil Change::Undo.new(Change.last, by: users(:one)).run
      assert_equal :message, step
    end
  end

  test "a connection that came before the first event does not hide that the event is missing" do
    connect(Source.create!(name: "GitHub"))

    assert_equal :event, step
  end

  test "a postie that has sent a message is past the first run, whatever it adds, loses or fails later" do
    source = Source.create!(name: "GitHub")
    receive_event(source, { connect(source, "eng") => :delivered }).deliveries.sole.update!(delivered_at: 1.day.ago)
    receive_event(source, { connect(source, "deploys") => :failed })
    Source.create!(name: "Shop")

    assert_predicate FirstRun.new, :over?
    assert_not_predicate FirstRun.new, :stuck?
  end

  test "a postie with a source that is older than any event is past the first run, whatever is left of its messages" do
    source = Source.create!(name: "GitHub")
    travel 90.days - 1.minute
    assert_equal :event, step
    travel 2.minutes
    assert_equal :over, step

    receive_event(source)
    assert_equal :over, step, "an event that goes nowhere"
    receive_event(source, { connect(source) => :failed })
    assert_equal :over, step, "a message that was not taken"

    source.delete_later
    assert_equal :source, step
  end

  test "a delivered message without a time is no news" do
    source = Source.create!(name: "GitHub")
    receive_event(source, { connect(source) => :delivered })

    assert_equal :over, step
  end

  test "a delivery from the start that is taken late does not bring the first run back" do
    source = Source.create!(name: "GitHub")
    connection = connect(source)
    first = receive_event(source, { connection => :retrying }).deliveries.sole
    receive_event(source, { connection => :delivered }).deliveries.sole.update!(delivered_at: 1.day.ago)

    first.update!(status: :delivered, delivered_at: Time.current)

    assert_equal :over, step
  end

  test "the first message is the one that was taken first" do
    source = Source.create!(name: "GitHub")
    connection = connect(source)
    late, early = Array.new(2) { receive_event(source, { connection => :delivered }).deliveries.sole }
    late.update!(delivered_at: 1.minute.ago)
    early.update!(delivered_at: 2.minutes.ago)

    assert_equal early, FirstRun.new.delivery
  end

  test "a first message that did not arrive is stuck, and one that waits for its first try is not" do
    source = Source.create!(name: "GitHub")
    connection = connect(source)

    { queued: false, retrying: true, failed: true }.each do |outcome, stuck|
      event = receive_event(source, { connection => outcome })

      first_run = FirstRun.new
      assert_equal [ :message, stuck, event, connection ], [ first_run.step, first_run.stuck?, first_run.event, first_run.connection ], outcome
    end
  end

  test "an event that the flow leaves out is the first message only when it leaves out all of them" do
    source = Source.create!(name: "GitHub", kind: "github")
    ping, run = { "ping" => {}, "workflow_run" => { action: "requested" } }.map { |event, body| source.receive(Webhook.new(headers: { "x-github-event" => event }, body: body.to_json)) }
    connection = connect(source).tap { it.update!(transform: Transform.starter("slack", "github")) }
    assert_equal [ :message, ping, nil ], FirstRun.new.then { [ it.step, it.event, it.delivery ] }

    skipped = run.deliveries.create!(connection:, status: :skipped)
    assert_equal [ :message, ping, nil ], FirstRun.new.then { [ it.step, it.event, it.delivery ] }

    ping.deliveries.create!(connection:, status: :skipped)
    assert_equal [ :message, ping, true ], FirstRun.new.then { [ it.step, it.event, it.stuck? ] }, "what had a delivery is not sent as if it had none"

    ping.delete
    assert_equal [ :message, run, skipped, true ], FirstRun.new.then { [ it.step, it.event, it.delivery, it.stuck? ] }
  end

  test "before a delivery, it is about the newest event of the connection's source" do
    github, shop = Source.create!(name: "GitHub"), Source.create!(name: "Shop")
    event = receive_event(github)
    newest = receive_event(shop)
    assert_equal newest, FirstRun.new.event

    connect(github)
    assert_equal event, FirstRun.new.event
  end

  test "a connection that goes while a page reads the first run stays what the page is about" do
    github, shop = Source.create!(name: "GitHub"), Source.create!(name: "Shop")
    event = receive_event(github)
    receive_event(shop)
    connection = connect(github)

    first_run = FirstRun.new
    assert_equal :message, first_run.step
    connection.destination.delete_later

    assert_equal [ connection, event ], [ first_run.connection, first_run.event ]
  end

  test "what is deleted while the first run is read is in all of it or in nothing of it" do
    source = Source.create!(name: "GitHub", kind: "github")
    connection = connect(source)
    receive_event(source, { connection => :failed })
    whole = [ :message, "GitHub to deploys", "GitHub", 404 ]

    { connection => [ :place, nil, "GitHub", nil ], connection.destination => [ :place, nil, "GitHub", nil ], source => [ :source, nil, nil, nil ] }.each do |thing, rest|
      read = []
      (0..queries_of { FirstRun.new }).each do |number|
        ActiveRecord::Base.transaction(requires_new: true) do
          ActiveRecord::Base.lease_connection.materialize_transactions
          before_query(number, -> { thing.class.where(id: thing.id).delete_all }) do
            read << FirstRun.new.then { [ it.step, it.connection&.name, it.event&.source&.name, it.delivery&.last_attempt&.response_code ] }
          end
          raise ActiveRecord::Rollback
        end
      end

      assert_equal [ rest, whole ], read.uniq, thing.name
    end
  end

  private
    def step
      FirstRun.new.step
    end
end
