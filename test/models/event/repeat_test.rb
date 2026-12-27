require "test_helper"

class Event::RepeatTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    Event.delete_all
    @source = sources(:github)
    @destination = Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a")
  end

  test "an event with an id that its source got in the last 7 days is a repeat, and goes nowhere" do
    connect
    original = repeats = nil
    assert_enqueued_jobs(1) { original = receive("72d3162e") }
    assert_no_enqueued_jobs { repeats = Array.new(2) { receive("72d3162e") } }

    assert_not original.repeat?
    assert_equal [ original.id ] * 2, repeats.map(&:repeat_of_id)
    assert_equal [ original ], Event.where.not(sent_at: nil)
    assert_empty repeats.flat_map(&:deliveries)
  end

  test "another id, another source and no id make no repeat" do
    receive("72d3162e")

    assert_not receive("another").repeat?
    assert_not receive("72d3162e", source: sources(:shop)).repeat?
    assert_not receive(nil).repeat?
    assert_not receive(nil).repeat?
  end

  test "no two samples of a kind are repeats" do
    Source::Kind::ALL.each do |kind|
      @source.update!(kind: kind.key)

      assert_empty Array.new(2) { @source.receive(@source.sample(kind)) }.select(&:repeat?), kind.key
    end
  end

  test "an id counts again 7 days after the last time it came" do
    original = travel_to(9.days.ago) { receive("72d3162e") }
    repeat = travel_to(3.days.ago) { receive("72d3162e") }

    assert_equal original.id, repeat.repeat_of_id
    assert_equal original.id, receive("72d3162e").repeat_of_id
    assert_not travel_to(8.days.from_now) { receive("72d3162e") }.repeat?
  end

  test "a repeat says what it repeats after that event is gone" do
    original, repeat = receive("72d3162e"), receive("72d3162e")

    original.destroy!

    assert_equal original.id, repeat.reload.repeat_of_id
    assert_equal original.id, receive("72d3162e").repeat_of_id
  end

  test "nobody needs the failed message of an event any more where a person sends a repeat of it" do
    here, moved = connect, connect
    long_ago = travel_to(8.days.ago) { receive("72d3162e") }
    original, repeat, another = receive("72d3162e"), receive("72d3162e"), receive("another")
    fail_at here, long_ago, original, another
    fail_at moved, original
    moved.update!(source: sources(:shop))

    repeat.release

    unneeded = Delivery.dismissed.sole
    assert_equal [ original, here, nil ], [ unneeded.event, unneeded.connection, unneeded.dismissed_by ]
    assert_equal 3, Delivery.failed.count
  end

  test "of two repeats that a person sends, nobody needs the first where it failed, and its cause is over" do
    connection = connect
    _, first, second = Array.new(3) { receive("72d3162e") }
    first.release
    fail_at connection, first

    second.release

    assert_predicate first.deliveries.sole, :dismissed?
    assert_empty Cause.unsettled
  end

  private
    def connect
      Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))
    end

    def fail_at(connection, *events)
      cause = Cause.behind(:setup, @destination)
      connection.deliveries.where(event: events).update_all(status: :failed, cause_id: cause.id)
    end

    def receive(id, source: @source)
      source.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => id }.compact, body: "{}"))
    end
end
