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

  test "nor does it take a server on this machine for Discord" do
    output = run_in_production(<<~RUBY)
      puts Destination::Discord.new(name: "deploys", webhook_url: "http://127.0.0.1:3901/api/webhooks/1/a").valid?
    RUBY

    assert_equal "false\n", output.lines.last
  end

  test "postie runs a transform and sends its message with the libraries that production loads" do
    slack = start_slack

    run_in_production <<~RUBY
      event = Event.new(id: 1, source: Source.new(name: "github"), headers: {}, body: "{}", what: "order.paid: Order 1042", created_at: Time.current)
      Transform.run(Transform.starter("slack"), event.envelope, "slack") => Transform::Sent(payload:)
      Destination::Slack.new(webhook_url: "#{slack.url}/services/deploys").deliver(Destination::Message.new(id: "postie-1", payload:, event:))
    RUBY

    assert_equal [ "<https://postie.example.com/events/1|order.paid: Order 1042> · github" ], texts_sent_to(slack)
  end

  private
    def run_in_production(script)
      output, status = boot(script, { "DATABASE_URL" => database_url })
      assert status.success?, output

      output
    end

    def database_url
      Destination.connection_db_config.configuration_hash => { username:, password:, host:, port:, database: }

      "postgresql://#{username}:#{password}@#{host}:#{port}/#{database}"
    end
end
