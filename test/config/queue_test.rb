require "test_helper"

class QueueTest < ActiveSupport::TestCase
  test "a stop waits as long for a message on its way as postie waits for the answer to it" do
    longest_try = Destination::OverHttp::TIMEOUTS.values_at(:open_timeout, :read_timeout).sum

    assert_operator SolidQueue.shutdown_timeout, :>=, longest_try
  end
end
