require "test_helper"

class DestinationLoggingTest < ActionDispatch::IntegrationTest
  test "the log has no Slack URL" do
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
end
