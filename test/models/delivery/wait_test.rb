require "test_helper"
require "test_helpers/delivery_test_helper"

class Delivery::WaitTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    freeze_time
    @connection = connect(sources(:github))
    @delivery = receive_event(sources(:github), { @connection => :retrying }).deliveries.sole
  end

  test "a delivery waits for its next try, for the rest of its burst, or for its turn, and is on its way when none holds it" do
    assert_equal :retry, @delivery.wait

    @delivery.update!(bundle_at: @delivery.next_attempt_at)
    assert_equal :burst, @delivery.wait

    @delivery.update!(next_attempt_at: Time.current)
    assert_nil @delivery.wait, "a burst that was made due goes now"

    @connection.destination.update_columns(next_turn_at: 1.second.from_now)
    assert_equal :turn, @delivery.wait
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
