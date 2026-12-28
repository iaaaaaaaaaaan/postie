require "test_helper"
require "test_helpers/production_boot"

class ProductionBlankVariablesTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = <<~RUBY
    puts({
      deliveries: ActionMailer::Base.perform_deliveries,
      from: ApplicationMailer.default[:from],
      smtp: ActionMailer::Base.smtp_settings,
      oidc: Rails.configuration.x.oidc,
      events_kept_for: Event::KEPT_FOR.inspect
    }.to_json)
  RUBY

  MAIL = { "SMTP_ADDRESS" => "smtp.example.com", "MAILER_FROM_ADDRESS" => "hello@example.com" }
  OIDC = { "OIDC_ISSUER" => "https://idp.example.com", "OIDC_CLIENT_ID" => "postie" }
  SECRETS = { oidc: { client_secret: "a client secret" } }

  test "postie starts with mail and SSO on" do
    assert_pattern { settings(MAIL.merge(OIDC)) => { deliveries: true, oidc: { issuer: "https://idp.example.com" } } }
  end

  # Each of postie's own variables that it starts without, with the variables that make it count.
  {
    "SMTP_ADDRESS" => MAIL,
    "SMTP_PORT" => MAIL,
    "SMTP_AUTHENTICATION" => MAIL,
    "OIDC_ISSUER" => OIDC,
    "EVENT_RETENTION_DAYS" => {}
  }.each do |name, others|
    test "postie takes an empty #{name} as one that is not set" do
      assert_equal settings(others.merge(name => nil)), settings(others.merge(name => ""))
    end
  end

  private
    def settings(variables)
      output, status = boot(SCRIPT, variables, credentials: SECRETS)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true)
    end
end
