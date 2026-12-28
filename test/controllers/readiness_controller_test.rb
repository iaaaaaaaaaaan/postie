require "test_helper"

class ReadinessControllerTest < ActionDispatch::IntegrationTest
  # The test database has no tables of the queue, and these go with the transaction of the test.
  setup do
    ActiveRecord::Schema.verbose = false
    load Rails.root.join("db/queue_schema.rb")
  end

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

  private
    def start_worker(kind: "Worker")
      SolidQueue::Process.register(kind:, name: "test", pid: 1)
    end
end
