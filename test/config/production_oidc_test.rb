require "test_helper"
require "test_helpers/production_boot"

class ProductionOidcTest < ActiveSupport::TestCase
  include ProductionBoot

  OIDC = {
    "OIDC_ISSUER" => "https://idp.example.com",
    "OIDC_CLIENT_ID" => "postie",
    "OIDC_CLIENT_SECRET" => "a client secret"
  }

  SCRIPT = <<~'RUBY'
    Config = Struct.new(:authorization_endpoint, :token_endpoint, :userinfo_endpoint, :jwks_uri)
    OpenIDConnect::Discovery::Provider::Config.define_singleton_method(:discover!) do |issuer|
      Config.new(*%w[ authorize token userinfo jwks ].map { "#{issuer}/#{it}" })
    end

    browser = Rack::MockRequest.new(Rails.application)
    cookie_of = ->(answer) { Array(answer.headers["set-cookie"]).first[/\A[^;]+/] }
    headers = { "HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0 Safari/537.36" }
    page = browser.get("https://postie.example.com/session/new", headers)
    token = page.body[%r{action="/auth/oidc">.*?name="authenticity_token" value="([^"]+)"}m, 1]
    cookie = cookie_of.call(page)
    sso = browser.post("https://postie.example.com/auth/oidc", **headers, "HTTP_COOKIE" => cookie, params: { authenticity_token: token })
    if state = sso.location&.then { Rack::Utils.parse_query(URI(it).query)["state"] }
      callback = browser.get("https://postie.example.com/auth/oidc/callback?state=#{state}", **headers, "HTTP_COOKIE" => cookie_of.call(sso))
      alert = browser.get(callback.location, **headers, "HTTP_COOKIE" => cookie_of.call(callback)).body[/Sign-in with SSO failed\. Try again\./]
    end

    forged = { **headers, "HTTP_HOST" => "forged.example.com", "HTTP_COOKIE" => cookie }
    forged_sso = browser.post("https://postie.example.com/auth/oidc", **forged, params: { authenticity_token: token })
    if forged_sso.location&.start_with?("/auth/failure")
      failure = browser.get(forged_sso.location, **forged)
      forged_alert = browser.get(failure.location, **forged, "HTTP_COOKIE" => cookie_of.call(failure)).body[/Sign-in with SSO failed\. Try again\./]
    end
    forged_callback = browser.get("https://postie.example.com/auth/oidc/callback?code=a-code&state=a-state", **forged)

    puts({
      button: page.body.include?("Sign in with SSO"),
      sso: [ sso.status, sso.location ],
      callback: [ callback&.status, callback&.location, alert ],
      forged: [ forged_sso.location, forged_alert, forged_callback.location ]
    }.to_json)
  RUBY

  test "SSO leads to the identity provider and back to BASE_URL alone" do
    output, status = boot(SCRIPT, REQUIRED.merge(OIDC))
    assert status.success?, output
    answers = JSON.parse(output.lines.last)

    assert answers["button"]
    assert_equal 302, answers["sso"].first
    provider, query = answers["sso"].last.split("?")
    assert_equal "https://idp.example.com/authorize", provider
    expected = {
      "client_id" => "postie",
      "redirect_uri" => "https://postie.example.com/auth/oidc/callback",
      "response_type" => "code",
      "scope" => "openid email profile",
      "code_challenge_method" => "S256"
    }
    assert_equal expected, Rack::Utils.parse_query(query).slice(*expected.keys)

    failed = "Sign-in with SSO failed. Try again."
    without_a_code = [ 302, "https://postie.example.com/session/new", failed ]
    assert_equal without_a_code, answers["callback"]

    wrong_host = "/auth/failure?message=invalid_host&strategy=oidc"
    assert_equal [ wrong_host, failed, wrong_host ], answers["forged"]
    assert_match "Authentication failure! invalid_host", output
    assert_no_match "OmniAuth is building callback URLs from the request's host", output
  end
end
