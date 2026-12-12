require "test_helper"
require "test_helpers/slack_test_helper"

class SlackLoggingTest < ActionDispatch::IntegrationTest
  include SlackTestHelper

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
    assert_no_match(/hooks.slack.com|secret/, log)
  end

  [ "/services/secret", "/status/404" ].each do |path|
    test "the log of a delivery to #{path} has no Slack URL" do
      slack = start_slack
      connect sources(:github), "#{slack.url}#{path}"
      post hook_path(sources(:github).token), params: +"{}"

      log = capture_log { perform_enqueued_jobs }

      assert_equal 1, slack.messages.size
      assert_match "DeliveryJob", log
      assert_no_match(/#{slack.url}|#{path}/, log)
    end
  end
end
