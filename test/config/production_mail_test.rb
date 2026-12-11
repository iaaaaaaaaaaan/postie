require "test_helper"
require "open3"

class ProductionMailTest < ActiveSupport::TestCase
  MAIL = {
    "SMTP_ADDRESS" => "smtp.example.com",
    "BASE_URL" => "https://postie.example.com",
    "MAILER_FROM_ADDRESS" => "hello@example.com"
  }

  test "mail is off without SMTP_ADDRESS" do
    start(MAIL.transform_values { nil }) => { deliveries:, link: }

    assert_equal false, deliveries
    assert URI(link).host
  end

  test "mail is on with SMTP_ADDRESS" do
    start => { deliveries:, link:, from:, smtp: }

    assert_equal true, deliveries
    assert_equal "https://postie.example.com/passwords/new", link
    assert_equal "hello@example.com", from
    assert_equal [ "smtp.example.com", 587, false, 30 ], smtp.values_at(:address, :port, :tls, :read_timeout)
  end

  test "port 465 uses TLS from the start" do
    start("SMTP_PORT" => "465") => { smtp: }

    assert_equal [ 465, true ], smtp.values_at(:port, :tls)
  end

  test "a link leads to the port in BASE_URL" do
    start("BASE_URL" => "http://localhost:8080") => { link: }

    assert_equal "http://localhost:8080/passwords/new", link
  end

  [ [ "BASE_URL", "" ], [ "BASE_URL", "postie.example.com" ], [ "BASE_URL", "https:/postie.example.com" ], [ "MAILER_FROM_ADDRESS", "" ] ].each do |name, value|
    test "postie does not start with SMTP_ADDRESS when #{name} is #{value.inspect}" do
      output, status = boot(name => value)

      assert_not status.success?
      assert_match name, output
    end
  end

  private
    def start(variables = {})
      output, status = boot(variables)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true)
    end

    def boot(variables)
      Open3.capture2e({ "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", **MAIL, **variables }, "bin/rails", "runner", <<~RUBY, chdir: Rails.root.to_s)
        puts({
          deliveries: ActionMailer::Base.perform_deliveries,
          link: ApplicationMailer.new.new_password_url,
          from: ApplicationMailer.default[:from],
          smtp: ActionMailer::Base.smtp_settings
        }.to_json)
      RUBY
    end
end
