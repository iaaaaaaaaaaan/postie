require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/queue_test_helper"

class DeliveryTest < ActionDispatch::IntegrationTest
  include SlackTestHelper
  include QueueTestHelper

  setup do
    @slack = start_slack
    @source = sources(:github)
  end

  test "a webhook arrives in Slack" do
    connect_with Transform.starter("slack")

    receive({ type: "order.paid", timestamp: "2026-12-27T09:30:00Z", data: { id: "ord_1042", name: "Order 1042" } })

    assert_empty @slack.messages
    run_due_jobs
    link = "http://example.com/projects/#{@source.project_id}/events/#{Event.last.id}"
    assert_equal [ "<#{link}|order.paid: Order 1042> · github" ], texts_sent_to(@slack)
    assert Delivery.sole.delivered?
  end

  test "a source without connections sends nothing" do
    connect sources(:shop), "#{@slack.url}/services/deploys"

    perform_enqueued_jobs { receive }

    assert_empty Delivery.all
    assert_empty @slack.messages
  end

  test "a webhook that is not stored sends nothing" do
    connect_with sending("Hello")

    Event.transaction do
      receive
      assert_equal 1, Delivery.count
      raise ActiveRecord::Rollback
    end

    assert_empty Delivery.all
    assert_no_enqueued_jobs
  end

  {
    "source" => -> { source_path(@source) },
    "destination" => -> { destination_path(@connection.destination) },
    "connection" => -> { connection_path(@connection) }
  }.each do |owner, path|
    test "a user can delete a #{owner} that has deliveries" do
      @connection = connect_with(sending("Hello"))
      receive
      sign_in_as users(:one)

      delete instance_exec(&path)

      assert_response :see_other

      travel 31.seconds
      Deletable.finish_deletions
      assert_empty Delivery.all
      run_due_jobs
      assert_empty @slack.messages
    end
  end

  private
    def connect_with(transform)
      connect @source, "#{@slack.url}/services/deploys", transform:
    end

    def receive(payload = {})
      post hook_path(@source.token), params: payload.to_json
      assert_response :accepted
    end
end
