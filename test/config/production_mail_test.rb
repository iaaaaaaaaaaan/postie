require "test_helper"
require "test_helpers/production_boot"

class ProductionMailTest < ActiveSupport::TestCase
  include ProductionBoot

  MAIL = { "SMTP_ADDRESS" => "smtp.example.com", "MAILER_FROM_ADDRESS" => "hello@example.com" }

  SCRIPT = <<~RUBY
    puts({
      deliveries: ActionMailer::Base.perform_deliveries,
      link: ApplicationMailer.new.new_password_url,
      from: ApplicationMailer.default[:from],
      smtp: ActionMailer::Base.smtp_settings
    }.to_json)
  RUBY

  test "mail is off without SMTP_ADDRESS" do
    start(MAIL.transform_values { nil }) => { deliveries: }

    assert_equal false, deliveries
  end

  test "mail is on with SMTP_ADDRESS" do
    start => { deliveries:, link:, from:, smtp: }

    assert_equal true, deliveries
    assert_equal "https://postie.example.com/passwords/new", link
    assert_equal "hello@example.com", from
    assert_equal [ "smtp.example.com", 587, "postie.example.com", false, 5, 60 ], smtp.values_at(:address, :port, :domain, :tls, :open_timeout, :read_timeout)
  end

  test "postie signs in to the SMTP server with the user name and password in the credentials" do
    start(credentials: { smtp: { user_name: "postie", password: "an SMTP password" } }) => { smtp: }

    assert_equal [ "postie", "an SMTP password" ], smtp.values_at(:user_name, :password)
  end

  test "port 465 uses TLS from the start" do
    start({ "SMTP_PORT" => "465" }) => { smtp: }

    assert_equal [ 465, true ], smtp.values_at(:port, :tls)
  end

  test "a link leads to the port in BASE_URL" do
    start({ "BASE_URL" => "http://localhost:8080" }) => { link: }

    assert_equal "http://localhost:8080/passwords/new", link
  end

  [ nil, "" ].each do |value|
    test "postie does not start with SMTP_ADDRESS when MAILER_FROM_ADDRESS is #{value.inspect}" do
      output, status = boot(SCRIPT, { **MAIL, "MAILER_FROM_ADDRESS" => value })

      assert_not status.success?
      assert_match "SMTP_ADDRESS needs MAILER_FROM_ADDRESS.", output
    end
  end

  private
    def start(variables = {}, credentials: {})
      output, status = boot(SCRIPT, { **MAIL, **variables }, credentials:)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true)
    end
end
