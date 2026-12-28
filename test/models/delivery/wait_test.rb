require "test_helper"
require "test_helpers/delivery_test_helper"

class Delivery::WaitTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    freeze_time
    @connection = connect(sources(:github))
    @delivery = receive_event(sources(:github), { @connection => :retrying }).deliveries.sole
  end

  test "a delivery waits for its next try, or for its turn, and is on its way when none holds it" do
    assert_equal :retry, @delivery.wait

    @delivery.update!(next_attempt_at: Time.current)
    assert_nil @delivery.wait

    @connection.destination.update_columns(next_turn_at: 1.second.from_now)
    assert_equal :turn, @delivery.wait
  end

  test "a delivery on its first try is not retrying, though that try ended while a page read it" do
    delivery = receive_event(sources(:github), { @connection => :queued }).deliveries.sole
    delivery.update!(next_attempt_at: Time.current)
    travel 1.second
    delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 200)

    assert_equal :queued, delivery.state
    delivery.update!(next_attempt_at: 1.minute.from_now)
    assert_equal :retrying, delivery.state
  end

  test "what holds all of its connection comes first, and a destination that catches up holds nothing by itself" do
    @delivery.update!(next_attempt_at: Time.current)
    @connection.destination.update_columns(health: "catching_up", next_turn_at: 1.second.from_now)
    assert_equal :turn, @delivery.wait

    @connection.destination.update_columns(health: "throttled")
    assert_equal :throttled, @delivery.wait

    @connection.destination.update_columns(health: "down")
    assert_equal :down, @delivery.wait

    @connection.pause
    assert_equal :paused, @delivery.wait

    @delivery.update!(status: :failed)
    assert_nil @delivery.wait
  end
end
