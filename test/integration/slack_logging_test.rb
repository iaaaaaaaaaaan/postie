require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/queue_test_helper"

class SlackLoggingTest < ActionDispatch::IntegrationTest
  include SlackTestHelper
  include QueueTestHelper

  test "the log of a destination has no Slack URL" do
    sign_in_as users(:one)

    log = capture_log do
      post destinations_path, params: { destination: { name: "alerts", webhook_url: "https://hooks.slack.com/services/secret" } }
      assert_response :redirect

      patch destination_path(Destination.find_by!(name: "alerts")), params: { destination: { webhook_url: "https://hooks.slack.com/services/new-secret" } }
      assert_response :redirect

      post destinations_path, params: { destination: { name: "alerts", webhook_url: "https://hooks.slack.com/services/secret?" } }
      assert_response :unprocessable_content
    end

    assert_match "DestinationsController#create", log
    assert_match "INSERT INTO \"destinations\"", log
    assert_no_match(/hooks.slack.com|(?<!_)secret/, log)
  end

  { "/services/secret" => 200, "/status/404" => 404 }.each do |path, status|
    test "the log of a delivery to #{path} has no Slack URL, no message and no answer" do
      slack = start_slack { [ status, {}, [ "a private answer about #{path}" ] ] }
      connect sources(:github), "#{slack.url}#{path}", transform: sending("a private note")
      post hook_path(sources(:github).token), params: +"{}"

      log = capture_log { run_due_jobs }

      assert_equal 1, slack.messages.size
      assert_match "DeliveryJob", log
      assert_match "INSERT INTO \"attempts\"", log
      assert_no_match(/#{slack.url}|#{path}|private/, log)
    end
  end
end
