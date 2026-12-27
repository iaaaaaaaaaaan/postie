require "test_helper"
require "test_helpers/delivery_test_helper"

class OpenPagesTest < ActionCable::TestCase
  include DeliveryTestHelper

  setup { @event = events(:push) }

  test "an event that arrives is a signal to the wire, without a word about it" do
    assert_broadcasts("wire", 1) { receive_event(sources(:github), body: '{"note":"private"}') }

    assert_no_match "private", broadcasts("wire").last
  end

  test "a request that is refused is a signal to the wire" do
    assert_broadcasts("wire", 1) { sources(:github).receive(Webhook.new(body: "private")) }
  end

  test "large refused requests that postie checked again are a signal to the wire" do
    assert_broadcasts("wire", 1) { RecheckRefusedRequestsJob.perform_now(sources(:github).id) }
  end

  test "a sender that checks the URL of a source is a signal to the wire" do
    sources(:github).update!(kind: "sns")

    assert_broadcasts("wire", 1) { sources(:github).receive(Webhook.new(headers: { "x-amz-sns-message-type" => "UnsubscribeConfirmation" }, body: "{}")) }
  end

  test "a delivery that changes is a signal to the wire and to the page of its event" do
    connection = connect(sources(:github))
    delivery = @event.deliveries.create!(connection:)

    assert_broadcasts("wire", 1) do
      assert_broadcasts(@event.to_gid_param, 1) { delivery.update!(status: :delivered) }
    end
  end

  test "a failure that a person lets go of is a signal to the wire and to the page of its event" do
    receive_event(sources(:github), { connect(sources(:github)) => :failed })

    assert_broadcasts("wire", 1) do
      assert_broadcasts(Event.last.to_gid_param, 1) { Delivery.failed.dismiss(by: users(:one)) }
    end
  end

  test "a field that is gone, and that a person knows of, is a signal to the wire" do
    connection = connect(sources(:github))

    assert_broadcasts("wire", 1) { lose(connection, "body.number") }
    assert_broadcasts("wire", 1) { connection.lost_fields.sole.close }
  end

  test "a connection that a person makes, pauses, resumes, changes or deletes is a signal to the wire" do
    connection = connect(sources(:github))
    assert_broadcasts("wire", 1) { connection.dup.save! }

    assert_broadcasts("wire", 1) { connection.pause }
    assert_broadcasts("wire", 1) { connection.resume }
    assert_broadcasts("wire", 1) { connection.update!(transform: sending("Another push")) }
    assert_broadcasts("wire", 1) { connection.destroy! }
  end

  test "a destination is a signal to the wire when the pages say something else about it, and not at each turn" do
    freeze_time
    destination = connect(sources(:github)).destination
    delivery = receive_event(sources(:github), { destination.connections.sole => :queued }).deliveries.sole
    exchange = Destination::Exchange.new(request_line: "POST /", request_headers: {}, request_body: "{}", response_code: 503, response_body: "busy", error: nil)
    hear = ->(outcome) { destination.hear(delivery, outcome, Time.current) }
    busy, asks_to_wait = [ nil, 30 ].map { |wait| Destination::Retry.new(exchange:, wait:) }

    assert_broadcasts("wire", 1) { hear.(busy) }
    assert_no_broadcasts("wire") { hear.(busy) }
    assert_broadcasts("wire", 1) { hear.(busy) }
    assert destination.down?
    assert_broadcasts("wire", 1) { hear.(Destination::Delivered.new(exchange:)) }
    assert destination.catching_up?
    assert_broadcasts("wire", 1) { hear.(asks_to_wait) }
    assert_no_broadcasts("wire") { hear.(asks_to_wait) }
    travel 10.seconds
    assert_broadcasts("wire", 1) { hear.(asks_to_wait) }

    delivery.delete
    travel 30.seconds
    assert_broadcasts("wire", 1) { destination.take_turns }
    assert destination.up?
    assert_no_broadcasts("wire") { destination.line_up || destination.take_turns }
  end

  test "a repeat that a person sends anyway is a signal to the wire and to its page" do
    connect(sources(:github))
    _, repeat = Array.new(2) { receive_event(sources(:github), sender_id: "1") }

    assert_broadcasts("wire", 1) do
      assert_broadcasts(repeat.to_gid_param, 1) { repeat.send_anyway }
    end
  end

  test "nothing that is rolled back is a signal" do
    assert_no_broadcasts("wire") do
      Event.transaction do
        receive_event(sources(:github))
        raise ActiveRecord::Rollback
      end
    end
  end

  test "an event is kept when the open pages cannot be told" do
    Turbo::StreamsChannel.define_singleton_method(:broadcast_refresh_to) { |*| raise "the cable database is down: private" }
    log = capture_log { receive_event(sources(:github)) }

    assert_match "The open pages were not told of a change: RuntimeError", log
    assert_no_match "private", log
    assert_equal 2, Event.count
  ensure
    Turbo::StreamsChannel.singleton_class.remove_method(:broadcast_refresh_to)
  end

  test "a deletion is a signal to the wire when it is announced, taken back and done" do
    source = sources(:shop)

    assert_broadcasts("wire", 1) { source.delete_later }
    assert_broadcasts("wire", 1) { Change::Undo.new(Change.last, by: users(:one)).run }
    source.delete_later
    Change.last.update_columns(deletes_at: 1.second.ago)
    assert_broadcasts("wire", 1) { Change.last.finish_deletion }
  end
end
