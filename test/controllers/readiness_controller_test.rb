require "test_helper"
require "test_helpers/worker_test_helper"

class ReadinessControllerTest < ActionDispatch::IntegrationTest
  include WorkerTestHelper

  setup :create_queue_tables

  test "postie is ready while it can store webhooks and a worker runs" do
    start_worker

    get "/ready"

    assert_response :ok
    assert_equal "postie is ready.\n", response.body
  end

  test "postie is not ready without a worker" do
    start_worker kind: "Dispatcher"

    get "/ready"

    assert_response :service_unavailable
    assert_equal "The background jobs do not run, so postie sends no message.\n", response.body
  end

  test "postie is not ready when its worker has not been heard of for 5 minutes" do
    start_worker
    travel 5.minutes + 1.second

    get "/ready"

    assert_response :service_unavailable
  end

  test "postie is not ready when it cannot write to its database" do
    start_worker

    database = ApplicationRecord.connection
    database.execute "PRAGMA query_only = ON"
    get "/ready"

    assert_response :service_unavailable
    assert_match(/\Apostie cannot store webhooks\. .*readonly database/, response.body)
  ensure
    database.execute "PRAGMA query_only = OFF"
  end
end
