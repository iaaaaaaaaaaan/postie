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

  test "a sender that checks the URL of a source is a signal to the wire" do
    sources(:github).update!(kind: "dropbox")

    assert_broadcasts("wire", 1) { sources(:github).check_url }
  end

  test "a delivery that changes is a signal to the wire and to the page of its event" do
    connection = connect(sources(:github))
    delivery = @event.deliveries.create!(connection:)

    assert_broadcasts("wire", 1) do
      assert_broadcasts(@event.to_gid_param, 1) { delivery.update!(status: :delivered) }
    end
  end

  test "a field that is gone, and that a person knows of, is a signal to the wire" do
    connection = connect(sources(:github))

    assert_broadcasts("wire", 1) { connection.lost_fields.create!(path: "body.number", read_as: [ "text" ], since: Time.current, last_had_id: @event.id, last_event_id: @event.id) }
    assert_broadcasts("wire", 1) { connection.lost_fields.sole.close }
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
