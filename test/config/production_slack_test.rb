require "test_helper"
require "test_helpers/production_boot"

class ProductionSlackTest < ActiveSupport::TestCase
  include ProductionBoot

  test "postie sends only to Slack" do
    urls = [ "https://hooks.slack.com/services/a", "http://127.0.0.1:3901/a", "http://hooks.slack.com/a", "https://example.com/a" ]

    output, status = boot(<<~RUBY, "DATABASE_URL" => database_url)
      puts #{urls}.select { |webhook_url| Destination::Slack.new(name: "deploys", webhook_url:).valid? }.to_json
    RUBY

    assert status.success?, output
    assert_equal urls.first(1), JSON.parse(output.lines.last)
  end

  private
    def database_url
      Destination.connection_db_config.configuration_hash => { username:, password:, host:, port:, database: }

      "postgresql://#{username}:#{password}@#{host}:#{port}/#{database}"
    end
end
