require "test_helper"
require "test_helpers/production_boot"
require "test_helpers/slack_test_helper"

# Each start takes seconds, so a test asks one start as much as it can.
class ProductionTest < ActiveSupport::TestCase
  include ProductionBoot
  include SlackTestHelper

  MAIL = {
    "SMTP_ADDRESS" => "smtp.example.com",
    "MAILER_FROM_ADDRESS" => "hello@example.com"
  }
  SSO = {
    "OIDC_ISSUER" => "https://idp.example.com",
    "OIDC_CLIENT_ID" => "postie",
    "OIDC_CLIENT_SECRET" => "a client secret"
  }
  OPTIONAL = {
    **MAIL,
    **SSO,
    "SMTP_PORT" => "465",
    "SMTP_AUTHENTICATION" => "login",
    "SMTP_USERNAME" => "postie",
    "SMTP_PASSWORD" => "an SMTP password",
    "SCIM_TOKEN" => "a-scim-token",
    "EVENT_RETENTION_DAYS" => "7"
  }

  SETTINGS = <<~'RUBY'
    keys = ActiveRecord::Encryption.config
    browser = Rack::MockRequest.new(Rails.application)
    scim = ->(token) do
      headers = { "HTTP_AUTHORIZATION" => "Bearer #{token}" }
      browser.get("https://postie.example.com/scim/v2/ServiceProviderConfig", headers).status
    end

    page = browser.get("http://postie.example.com/session/new")

    puts({
      link: Rails.application.routes.url_helpers.event_url(1, 7),
      link_in_mail: ApplicationMailer.new.new_password_url,
      mail: ActionMailer::Base.perform_deliveries,
      from: ApplicationMailer.default[:from],
      smtp: ActionMailer::Base.smtp_settings,
      secret: Rails.application.secret_key_base,
      keys: [ keys.primary_key, keys.deterministic_key, keys.key_derivation_salt ],
      sso: Rails.configuration.x.oidc,
      sso_paths: [ browser.get("/auth/oidc/callback"), browser.get("/auth/failure") ].map(&:status),
      scim: [ scim.call("a-scim-token"), scim.call("a-wrong-token"), scim.call("") ],
      events_kept_for: Event::KEPT_FOR.inspect,
      page_over_http: page.status,
      browsers_use_https_for: page.headers["strict-transport-security"],
      secure_cookies: Array(page.headers["set-cookie"]).map { |cookie| cookie.include?("; secure") }
    }.to_json)
  RUBY

  test "with every variable set, each reaches its place" do
    settings = settings_with(REQUIRED.merge(OPTIONAL))

    assert_equal "https://postie.example.com/projects/1/events/7", settings[:link]
    assert_equal "https://postie.example.com/passwords/new", settings[:link_in_mail]
    assert_equal "a secret", settings[:secret]
    assert_equal [ "a primary key", "a deterministic key", "a salt" ], settings[:keys]
    assert_equal true, settings[:mail]
    assert_equal "hello@example.com", settings[:from]
    assert_equal(
      {
        user_name: "postie",
        password: "an SMTP password",
        address: "smtp.example.com",
        port: 465,
        domain: "postie.example.com",
        authentication: "login",
        tls: true,
        open_timeout: 5,
        read_timeout: 60
      },
      settings[:smtp]
    )
    assert_equal(
      { issuer: "https://idp.example.com", client_id: "postie", client_secret: "a client secret" },
      settings[:sso]
    )
    assert_equal [ 200, 401, 401 ], settings[:scim]
    assert_equal "7 days", settings[:events_kept_for]
    assert_equal 200, settings[:page_over_http]
    assert_equal "max-age=#{1.week.to_i}", settings[:browsers_use_https_for]
    assert_equal [ true ], settings[:secure_cookies]
  end

  test "with every other variable empty, mail, SSO and SCIM are off" do
    empty = OPTIONAL.transform_values { "" }
    settings = settings_with(REQUIRED.merge(empty, "BASE_URL" => "http://localhost:8080"))

    assert_equal "http://localhost:8080/projects/1/events/7", settings[:link]
    assert_equal "http://localhost:8080/passwords/new", settings[:link_in_mail]
    assert_equal false, settings[:mail]
    assert_empty settings[:sso]
    assert_equal [ 404, 404 ], settings[:sso_paths]
    assert_equal [ 401, 401, 401 ], settings[:scim]
    assert_equal "30 days", settings[:events_kept_for]
    assert_equal 200, settings[:page_over_http]
    assert_nil settings[:browsers_use_https_for]
    assert_equal [ false ], settings[:secure_cookies]
  end

  { "not set" => {}, "empty" => OPTIONAL.except(*MAIL.keys).transform_values { "" } }.each do |state, others|
    test "mail needs only a server and a sender, with the others #{state}" do
      settings = settings_with(REQUIRED.merge(MAIL, others))

      assert_equal true, settings[:mail]
      assert_equal [ 587, false ], settings[:smtp].values_at(:port, :tls)
      assert_equal [ nil, nil, nil ], settings[:smtp].values_at(:authentication, :user_name, :password)
    end
  end

  { "not set" => {}, "empty" => REQUIRED.transform_values { "" } }.each do |state, variables|
    test "postie names each variable that it needs when it is #{state}" do
      assert_does_not_start variables, "postie does not start without #{REQUIRED.keys.to_sentence}."
    end
  end

  test "postie does not take SECRET_KEY_BASE_DUMMY for the build of the image when it is empty" do
    assert_does_not_start REQUIRED.except("BASE_URL").merge("SECRET_KEY_BASE_DUMMY" => ""), "without BASE_URL."
  end

  %w[ postie.example.com https:/postie.example.com ftp://postie.example.com ].each do |base_url|
    test "postie does not start with #{base_url} for BASE_URL" do
      assert_does_not_start REQUIRED.merge("BASE_URL" => base_url), "BASE_URL must be an http or https URL."
    end
  end

  %w[ 0 -1 30.5 30d "30" ].each do |days|
    test "postie does not start with #{days} for EVENT_RETENTION_DAYS" do
      assert_does_not_start REQUIRED.merge("EVENT_RETENTION_DAYS" => days),
        "EVENT_RETENTION_DAYS must be a whole number, 1 or more."
    end
  end

  %w[ BASE_URL SMTP_PORT EVENT_RETENTION_DAYS ].each do |name|
    test "postie names #{name}, and not the password that somebody put there" do
      output, status = boot("", REQUIRED.merge(MAIL, name => "a password"))

      assert_not status.success?
      assert_match "#{name} must be", output
      assert_no_match "a password", output
    end
  end

  [ MAIL, SSO ].each do |variables|
    switch, *needed = variables.keys

    needed.product([ nil, "" ]).each do |name, value|
      test "postie does not start with #{switch} when #{name} is #{value.inspect}" do
        assert_does_not_start REQUIRED.merge(variables, name => value), "#{switch} needs #{name}."
      end
    end
  end

  test "the build of the image needs no variable, and gets no key" do
    script = "puts Rails.env; ActiveRecord::Encryption.config.primary_key"
    output, status = boot(script, "SECRET_KEY_BASE_DUMMY" => "1")

    assert_not status.success?
    assert_includes output.lines(chomp: true), "production"
    assert_match "Missing Active Record encryption credential", output
  end

  test "postie sends to no server on this machine, and a message goes out with the libraries that production has" do
    slack = start_slack
    script = <<~RUBY
      local = [
        Destination::Slack.new(name: "deploys", webhook_url: "http://127.0.0.1:3901/a"),
        Destination::Discord.new(name: "deploys", webhook_url: "http://127.0.0.1:3901/api/webhooks/1/a")
      ]
      local.each(&:validate)
      puts local.map { |destination| destination.errors[:webhook_url] }.to_json

      source = Source.new(project_id: 1, name: "github")
      event = Event.new(id: 1, source:, headers: {}, body: "{}", what: "Order 1042", created_at: Time.current)
      message = Transform.run(Transform.starter("slack"), event.envelope, "slack")
      Destination::Slack.new(webhook_url: "#{slack.url}/services/deploys").deliver(
        Destination::Message.new(id: "postie-1", payload: message.payload, event:)
      )
    RUBY
    database = { "PRIMARY_DATABASE_URL" => "sqlite3:#{Destination.connection_db_config.database}" }
    output, status = boot(script, REQUIRED.merge(database))

    assert status.success?, output
    assert_equal [ 1, 1 ], JSON.parse(output.lines.last).map(&:size)
    assert_equal [ "<https://postie.example.com/projects/1/events/1|Order 1042> · github" ], texts_sent_to(slack)
  end

  private
    def settings_with(variables)
      output, status = boot(SETTINGS, variables)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true)
    end

    def assert_does_not_start(variables, words)
      output, status = boot("", variables)

      assert_not status.success?
      assert_match words, output
    end
end
