require "test_helper"
require "test_helpers/endpoint_test_helper"

class WatchJobTest < ActiveJob::TestCase
  include EndpointTestHelper

  test "a second job for the same time does not look again" do
    site = start_endpoint { [ 200, {}, [ "[]" ] ] }
    watch = Watch.for_new_source(name: "Releases", url: site.url).tap(&:save!)

    2.times { WatchJob.perform_now(watch.id) }

    assert_equal 1, site.requests.size
    assert_equal 1, watch.looks.count
  end

  test "two jobs at most run at the same time, whatever they look at" do
    assert_equal [ 2, 1 ], [ WatchJob.concurrency_limit, [ WatchJob.new(1), WatchJob.new(2) ].map(&:concurrency_key).uniq.size ]
  end

  test "a watch that is gone" do
    assert_nothing_raised { WatchJob.perform_now(0) }
  end
end
