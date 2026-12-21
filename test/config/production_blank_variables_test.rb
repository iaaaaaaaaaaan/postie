require "test_helper"
require "test_helpers/production_boot"

class ProductionBlankVariablesTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = <<~RUBY
    puts({
      deliveries: ActionMailer::Base.perform_deliveries,
      from: ApplicationMailer.default[:from],
      smtp: ActionMailer::Base.smtp_settings,
      oidc: Rails.configuration.x.oidc
    }.to_json)
  RUBY

  MAIL = { "SMTP_ADDRESS" => "smtp.example.com", "MAILER_FROM_ADDRESS" => "hello@example.com" }
  OIDC = { "OIDC_ISSUER" => "https://idp.example.com", "OIDC_CLIENT_ID" => "postie" }
  SECRETS = { oidc: { client_secret: "a client secret" } }

  test "postie starts with mail and SSO on" do
    assert_pattern { settings(MAIL.merge(OIDC)) => { deliveries: true, oidc: { issuer: "https://idp.example.com" } } }
  end

  # Each of postie's own variables, with the variables that make it count.
  {
    "SMTP_ADDRESS" => MAIL, "MAILER_FROM_ADDRESS" => MAIL, "SMTP_PORT" => MAIL, "SMTP_AUTHENTICATION" => MAIL,
    "OIDC_ISSUER" => OIDC, "OIDC_CLIENT_ID" => OIDC
  }.each do |name, others|
    test "postie takes an empty #{name} as one that is not set" do
      assert_equal settings(others.merge(name => nil)), settings(others.merge(name => ""))
    end
  end

  test "postie starts with a variable that is not valid UTF-8" do
    output, status = boot("puts :started", { "LANG" => "C.UTF-8", "POSTIE_ADMIN_PASSWORD" => "\xFF\xFE".b })

    assert status.success?, output
  end

  [ nil, "" ].each do |value|
    test "the image runs postie with LOG_REQUESTS=false when LOG_REQUESTS is #{value.inspect}" do
      assert_equal "false", entrypoint(value)
    end
  end

  test "the image runs postie with the LOG_REQUESTS that an operator gives" do
    assert_equal "true", entrypoint("true")
  end

  private
    def entrypoint(log_requests)
      output, status = Open3.capture2e({ "PATH" => ENV["PATH"], "LOG_REQUESTS" => log_requests }, "bin/docker-entrypoint", "env", chdir: Rails.root.to_s, unsetenv_others: true)
      assert status.success?, output

      output[/^LOG_REQUESTS=(.*)$/, 1]
    end

    def settings(variables)
      output, status = boot(SCRIPT, variables, credentials: SECRETS)
      status.success? ? JSON.parse(output.lines.last, symbolize_names: true) : output.lines.first
    end
end
