require "test_helper"

class RecheckRefusedRequestsJobTest < ActiveJob::TestCase
  test "it takes turns with large deliveries" do
    assert_equal 1, RecheckRefusedRequestsJob.concurrency_limit
    assert_equal LargeDeliveryJob.new(1).concurrency_key, RecheckRefusedRequestsJob.new(2).concurrency_key
  end
end
