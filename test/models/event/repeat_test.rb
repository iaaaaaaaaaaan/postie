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
    assert_equal repeats, Event.held_back.order(:id)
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

  test "a person sends a repeat anyway, once" do
    original, repeat = receive("72d3162e"), receive("72d3162e")
    assert_equal 0, repeat.send_anyway
    assert repeat.held_back?

    connect
    assert_enqueued_jobs(1) { assert_equal 1, repeat.send_anyway }
    assert_no_enqueued_jobs { assert_equal 0, Event.find(repeat.id).send_anyway }
    assert_equal [ true, false, 1 ], [ repeat.repeat?, repeat.held_back?, repeat.deliveries.count ]
    assert_no_enqueued_jobs { assert_equal 0, original.send_anyway }
  end

  test "a repeat says what it repeats after that event is gone" do
    original, repeat = receive("72d3162e"), receive("72d3162e")

    original.destroy!

    assert_equal original.id, repeat.reload.repeat_of_id
    assert_equal original.id, receive("72d3162e").repeat_of_id
  end

  private
    def connect
      Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))
    end

    def receive(id, source: @source)
      source.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => id }.compact, body: "{}"))
    end
end
