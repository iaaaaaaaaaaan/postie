require "test_helper"

class Destination::SlackTest < ActiveSupport::TestCase
  URL = "https://hooks.slack.com/services/T000/B000/secret"

  test "a destination needs a name" do
    [ nil, "", " " ].each { |name| assert Destination::Slack.new(name:, webhook_url: URL).invalid?, name.inspect }
    assert Destination::Slack.new(name: "deploys", webhook_url: URL).valid?
  end

  [ URL, "https://hooks.slack.com/workflows/a-b_c/1", "http://127.0.0.1:3901/status/404" ].each do |webhook_url|
    test "the URL #{webhook_url} is accepted" do
      assert Destination::Slack.new(name: "deploys", webhook_url:).valid?
    end
  end

  [
    nil, "", "https://hooks.slack.com/", "http://hooks.slack.com/services/a", "https://hooks.slack.com.example.com/services/a",
    "https://hooks.slack.com@example.com/a", "https://hooks.slack.com/@example.com", "https://hooks.slack.com/a?b", "https://hooks.slack.com/a#b",
    " #{URL}", "#{URL}\n", "http://example.com/\n#{URL}", "https://hooks.slack.com/é",
    "http://127.0.0.1/a", "http://127.0.0.1:80@example.com/a", "http://127.0.0.1:a/", "http://localhost:3901/a"
  ].each do |webhook_url|
    test "the URL #{webhook_url.inspect} is refused" do
      destination = Destination::Slack.new(name: "deploys", webhook_url:)

      assert destination.invalid?
      assert_equal [ "Webhook URL must start with https://hooks.slack.com/" ], destination.errors.full_messages
    end
  end

  test "the database has no readable URL" do
    destination = Destination::Slack.create!(name: "deploys", webhook_url: URL)
    stored = Destination.connection.select_value("SELECT config FROM destinations WHERE id = #{destination.id}")

    assert_no_match "secret", stored
    assert_equal URL, Destination.find(destination.id).webhook_url
  end
end
