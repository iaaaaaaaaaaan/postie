require "test_helper"

class RecheckRefusedRequestsJobTest < ActiveJob::TestCase
  test "one runs at a time, since each holds a large body" do
    assert_equal 1, RecheckRefusedRequestsJob.concurrency_limit
    assert_equal RecheckRefusedRequestsJob.new(1).concurrency_key, RecheckRefusedRequestsJob.new(2).concurrency_key
  end
end
