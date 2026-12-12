require "test_helper"
require "test_helpers/production_boot"

class ProductionOidcTest < ActiveSupport::TestCase
  include ProductionBoot

  OIDC = { "OIDC_ISSUER" => "https://idp.example.com", "OIDC_CLIENT_ID" => "postie", "OIDC_CLIENT_SECRET" => "a client secret" }

  # Visits the sign-in page, then clicks the button for SSO. The identity provider answers discovery with its endpoints.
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
      # The identity provider returns with the state, and without a code or an error.
      callback = browser.get("https://postie.example.com/auth/oidc/callback?state=#{state}", **headers, "HTTP_COOKIE" => sso.headers["set-cookie"][/\A[^;]+/])
      alert = browser.get(callback.location, **headers, "HTTP_COOKIE" => callback.headers["set-cookie"][/\A[^;]+/]).body[/Sign-in with SSO failed\. Try again\./]
    end

    puts({
      button: page.body.include?("Sign in with SSO"),
      sso: [ sso.status, sso.location ],
      callback: [ callback&.status, callback&.location, alert ],
      paths: [ browser.post("/auth/oidc", headers), browser.get("/auth/oidc/callback", headers), browser.get("/auth/failure", headers) ].map(&:status)
    }.to_json)
  RUBY

  test "the button for SSO leads to the identity provider, which sends the user back to BASE_URL" do
    start(OIDC) => { button:, sso: [ status, location ] }

    assert button
    assert_equal 302, status
    assert_equal "https://idp.example.com/authorize", location.split("?").first
    assert_equal [ "postie", "https://postie.example.com/auth/oidc/callback", "code", "openid email", "S256" ],
      Rack::Utils.parse_query(URI(location).query).values_at("client_id", "redirect_uri", "response_type", "scope", "code_challenge_method")
  end

  test "a return without a code leads back to the sign-in page" do
    start(OIDC) => { callback: }

    assert_equal [ 302, "https://postie.example.com/session/new", "Sign-in with SSO failed. Try again." ], callback
  end

  [ nil, "" ].each do |issuer|
    test "SSO is off when OIDC_ISSUER is #{issuer.inspect}" do
      start(**OIDC, "OIDC_ISSUER" => issuer) => { button:, paths: }

      assert_not button
      assert_equal [ 404, 404, 404 ], paths
    end
  end

  %w[ OIDC_CLIENT_ID OIDC_CLIENT_SECRET ].product([ nil, "" ]).each do |name, value|
    test "postie does not start with OIDC_ISSUER when #{name} is #{value.inspect}" do
      output, status = boot(SCRIPT, **OIDC, name => value)

      assert_not status.success?
      assert_match name, output
    end
  end

  private
    def start(variables)
      output, status = boot(SCRIPT, variables)
      assert status.success?, output

      JSON.parse(output.lines.last, symbolize_names: true)
    end
end
