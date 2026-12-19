require "test_helper"
require "test_helpers/production_boot"
require "test_helpers/slack_test_helper"

class ProductionSlackTest < ActiveSupport::TestCase
  include ProductionBoot
  include SlackTestHelper

  test "postie sends only to Slack" do
    urls = [ "https://hooks.slack.com/services/a", "http://127.0.0.1:3901/a", "http://hooks.slack.com/a", "https://example.com/a" ]

    output = run_in_production(<<~RUBY)
      puts #{urls}.select { |webhook_url| Destination::Slack.new(name: "deploys", webhook_url:).valid? }.to_json
    RUBY

    assert_equal urls.first(1), JSON.parse(output.lines.last)
  end

  test "no chat takes a server on this machine for its platform" do
    output = run_in_production(<<~RUBY)
      accepted = {
        Discord: "http://127.0.0.1:3901/api/webhooks/1/a", Teams: "http://127.0.0.1:3901/workflows/a", GoogleChat: "http://127.0.0.1:3901/v1/spaces/a/messages?key=a&token=b"
      }.select { |kind, webhook_url| Destination.const_get(kind).new(name: "deploys", webhook_url:).valid? }
      puts({ accepted:, telegram: Destination::Telegram::API }.to_json)
    RUBY

    assert_equal({ "accepted" => {}, "telegram" => "https://api.telegram.org" }, JSON.parse(output.lines.last))
  end

  test "no tracker and no queue takes a server on this machine for its platform" do
    output = run_in_production(<<~RUBY)
      queue = Destination::Sqs.new(name: "orders", queue_url: "http://127.0.0.1:3901/123456789012/orders", access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "secretsecret")
      puts({ queue: queue.valid?, github: Destination::GithubIssues::API, linear: Destination::Linear::API }.to_json)
    RUBY

    assert_equal({ "queue" => false, "github" => "https://api.github.com", "linear" => "https://api.linear.app" }, JSON.parse(output.lines.last))
  end

  test "postie runs a transform and sends its message with the libraries that production loads" do
    slack = start_slack

    run_in_production <<~RUBY
      event = Event.new(id: 1, source: Source.new(name: "github"), headers: {}, body: "{}", created_at: Time.current)
      Transform.run(Transform.starter("slack"), event.envelope, "slack") => Transform::Sent(payload:)
      Destination::Slack.new(webhook_url: "#{slack.url}/services/deploys").deliver(Destination::Message.new(id: "postie-1", payload:, event:))
    RUBY

    assert_equal [ "New event from *github*: <https://postie.example.com/events/1|View>" ], texts_sent_to(slack)
  end

  private
    def run_in_production(script)
      output, status = boot(script, { "DATABASE_URL" => database_url, **%w[ TELEGRAM GITHUB LINEAR ].to_h { [ "#{it}_API_URL", "http://127.0.0.1:3901" ] } })
      assert status.success?, output

      output
    end

    def database_url
      Destination.connection_db_config.configuration_hash => { username:, password:, host:, port:, database: }

      "postgresql://#{username}:#{password}@#{host}:#{port}/#{database}"
    end
end
