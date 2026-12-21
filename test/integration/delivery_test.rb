require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/queue_test_helper"

class DeliveryTest < ActionDispatch::IntegrationTest
  include SlackTestHelper
  include QueueTestHelper

  MAIN = { "id" => "main", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.branch", "fns" => [] }, "op" => "is", "right" => "main" } ] }

  setup do
    @slack = start_slack
    @source = sources(:github)
  end

  test "a webhook arrives in Slack" do
    connect_with Transform.starter("slack")

    receive

    assert_empty @slack.messages
    run_due_jobs
    assert_equal [ "New event from *github*: <http://example.com/events/#{Event.last.id}|View>" ], texts_sent_to(@slack)
    assert Delivery.sole.delivered?
  end

  test "each connection of a source sends its own message" do
    connect_with sending("To ", path: "body.branch")
    connect_with sending("Release").tap { it["steps"].unshift(MAIN) }

    perform_enqueued_jobs { receive({ branch: "main" }) }

    assert_equal [ "Release", "To main" ], texts_sent_to(@slack).sort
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

  test "a delivery deleted before its job sends nothing" do
    connect_with sending("Hello")
    receive

    Delivery.sole.destroy!

    run_due_jobs
    assert_empty @slack.messages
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
      perform_enqueued_jobs only: DeletionJob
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
