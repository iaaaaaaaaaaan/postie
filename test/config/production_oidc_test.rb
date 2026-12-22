require "test_helper"
require "test_helpers/production_boot"

class ProductionOidcTest < ActiveSupport::TestCase
  include ProductionBoot

  OIDC = { "OIDC_ISSUER" => "https://idp.example.com", "OIDC_CLIENT_ID" => "postie" }
  CLIENT_SECRET = { oidc: { client_secret: "a client secret" } }

  SCRIPT = <<~'RUBY'
    Config = Struct.new(:authorization_endpoint, :token_endpoint, :userinfo_endpoint, :jwks_uri)
    OpenIDConnect::Discovery::Provider::Config.define_singleton_method(:discover!) do |issuer|
      Config.new(*%w[ authorize token userinfo jwks ].map { "#{issuer}/#{it}" })
    end

    browser = Rack::MockRequest.new(Rails.application)
    headers = { "HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0 Safari/537.36" }
    page = browser.get("https://postie.example.com/session/new", headers)
    token = page.body[%r{action="/auth/oidc">.*?name="authenticity_token" value="([^"]+)"}m, 1]
    cookie = page.headers["set-cookie"][/\A[^;]+/]
    sso = browser.post("https://postie.example.com/auth/oidc", **headers, "HTTP_COOKIE" => cookie, params: { authenticity_token: token })
    if state = sso.location&.then { Rack::Utils.parse_query(URI(it).query)["state"] }
      callback = browser.get("https://postie.example.com/auth/oidc/callback?state=#{state}", **headers, "HTTP_COOKIE" => sso.headers["set-cookie"][/\A[^;]+/])
      alert = browser.get(callback.location, **headers, "HTTP_COOKIE" => callback.headers["set-cookie"][/\A[^;]+/]).body[/Sign-in with SSO failed\. Try again\./]
    end

    forged = { **headers, "HTTP_HOST" => "forged.example.com", "HTTP_COOKIE" => cookie }
    forged_sso = browser.post("https://postie.example.com/auth/oidc", **forged, params: { authenticity_token: token })
    if forged_sso.location&.start_with?("/auth/failure")
      failure = browser.get(forged_sso.location, **forged)
      forged_alert = browser.get(failure.location, **forged, "HTTP_COOKIE" => failure.headers["set-cookie"][/\A[^;]+/]).body[/Sign-in with SSO failed\. Try again\./]
    end
    forged_callback = browser.get("https://postie.example.com/auth/oidc/callback?code=a-code&state=a-state", **forged)

    puts({
      button: page.body.include?("Sign in with SSO"),
      primary: Nokogiri::HTML(page.body).css(".button-primary").map { it.text.strip },
      sso: [ sso.status, sso.location ],
      callback: [ callback&.status, callback&.location, alert ],
      forged: [ forged_sso.location, forged_alert, forged_callback.location ],
      paths: [ browser.post("/auth/oidc", headers), browser.get("/auth/oidc/callback", headers), browser.get("/auth/failure", headers) ].map(&:status)
    }.to_json)
  RUBY

  test "the button for SSO leads to the identity provider, which sends the user back to BASE_URL" do
    start(OIDC) => { button:, sso: [ status, location ] }

    assert button
    assert_equal 302, status
    assert_equal "https://idp.example.com/authorize", location.split("?").first
    assert_equal [ "postie", "https://postie.example.com/auth/oidc/callback", "code", "openid email profile", "S256" ],
      Rack::Utils.parse_query(URI(location).query).values_at("client_id", "redirect_uri", "response_type", "scope", "code_challenge_method")
  end

  test "a return without a code leads back to the sign-in page" do
    start(OIDC) => { callback: }

    assert_equal [ 302, "https://postie.example.com/session/new", "Sign-in with SSO failed. Try again." ], callback
  end

  test "SSO on a host other than the one of BASE_URL fails, with no warning about the request host" do
    start(OIDC) => { forged: [ sso, alert, callback ], log: }

    assert_equal "/auth/failure?message=invalid_host&strategy=oidc", sso
    assert_equal "Sign-in with SSO failed. Try again.", alert
    assert_equal "/auth/failure?message=invalid_host&strategy=oidc", callback
    assert_match "Authentication failure! invalid_host", log
    assert_no_match "OmniAuth is building callback URLs from the request's host", log
  end

  [ nil, "" ].each do |issuer|
    test "SSO is off when OIDC_ISSUER is #{issuer.inspect}" do
      start(**OIDC, "OIDC_ISSUER" => issuer) => { button:, primary:, paths: }

      assert_not button
      assert_equal [ "Sign in" ], primary
      assert_equal [ 404, 404, 404 ], paths
    end
  end

  [ nil, "" ].each do |value|
    test "postie does not start with OIDC_ISSUER when OIDC_CLIENT_ID is #{value.inspect}" do
      output, status = boot(SCRIPT, { **OIDC, "OIDC_CLIENT_ID" => value }, credentials: CLIENT_SECRET)

      assert_not status.success?
      assert_match "OIDC_CLIENT_ID", output
    end
  end

  { "no oidc" => [ {}, ":oidc is blank" ], "an empty oidc.client_secret" => [ { oidc: { client_secret: "" } }, ":client_secret is blank" ] }.each do |state, (credentials, error)|
    test "postie does not start with OIDC_ISSUER when the credentials have #{state}" do
      output, status = boot(SCRIPT, OIDC, credentials:)

      assert_not status.success?
      assert_match error, output
    end
  end

  private
    def start(variables)
      output, status = boot(SCRIPT, variables, credentials: CLIENT_SECRET)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true).merge(log: output)
    end
end
