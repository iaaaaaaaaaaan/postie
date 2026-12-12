require "test_helper"

class Sessions::OidcControllerTest < ActionDispatch::IntegrationTest
  REFUSAL = "Your SSO account has no access to Postie. Ask a Postie user to add you."

  teardown { OmniAuth.config.mock_auth[:oidc] = nil }

  test "the first sign-in links the user with the verified email address" do
    sign_in_with_sso subject: "jun", email: "No-Password@Example.com"

    assert_redirected_to root_path
    assert_signed_in_as "no-password@example.com"
    assert_equal [ "https://idp.example.com", "jun" ], users(:no_password).reload.values_at(:oidc_issuer, :oidc_subject)
  end

  test "a later sign-in finds the user by the subject, even after the email address changes in postie" do
    sign_in_with_sso subject: "jun", email: "no-password@example.com"
    delete session_path
    users(:no_password).update!(email_address: "jun@example.com")

    sign_in_with_sso subject: "jun", email: "no-password@example.com", email_verified: false

    assert_redirected_to root_path
    assert_signed_in_as "jun@example.com"
  end

  test "the sign-in leads back to the screen that the visitor asked for" do
    get users_path
    sign_in_with_sso subject: "one", email: "one@example.com"

    assert_redirected_to users_url
  end

  {
    "an unknown email address" => [ "missing@example.com", true ],
    "an email address that is not verified" => [ "no-password@example.com", false ],
    "an email address with no verification" => [ "no-password@example.com", nil ],
    "a deactivated user" => [ "deactivated@example.com", true ]
  }.each do |claims, (email, email_verified)|
    test "sign-in refuses #{claims}" do
      assert_no_difference -> { User.count } do
        sign_in_with_sso(subject: "jun", email:, email_verified:)
      end

      assert_refused
      assert_nil User.find_by(oidc_subject: "jun")
    end
  end

  test "sign-in refuses the email address of a user linked to another subject" do
    users(:no_password).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "jun")

    sign_in_with_sso subject: "kim", email: "no-password@example.com"

    assert_refused
    assert_equal "jun", users(:no_password).reload.oidc_subject
  end

  test "sign-in refuses a deactivated user linked to the subject" do
    users(:deactivated).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "jun")

    sign_in_with_sso subject: "jun", email: "deactivated@example.com"

    assert_refused
  end

  test "the subject of a deactivated user links no other user" do
    users(:deactivated).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "jun")

    sign_in_with_sso subject: "jun", email: "no-password@example.com"

    assert_refused
    assert_nil users(:no_password).reload.oidc_subject
  end

  test "a failure at the identity provider has its own message" do
    OmniAuth.config.mock_auth[:oidc] = :invalid_credentials

    post "/auth/oidc"
    follow_redirect!
    assert_redirected_to "/auth/failure?message=invalid_credentials&strategy=oidc"

    follow_redirect!
    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
    assert_equal "Sign-in with SSO failed. Try again.", flash[:alert]
  end

  test "the sign-in page leads with the button for SSO, its one primary action" do
    get new_session_path

    assert_select "form[action='/auth/oidc'][method=post] button", "Sign in with SSO"
    assert_equal [ "Sign in with SSO", "email_address", "password", "Sign in", "Forgot password?" ],
      css_select("main button, main input:not([type=hidden]), main a").map { it.text.strip.presence || it["name"] }
    assert_equal [ "Sign in with SSO" ], css_select(".button-primary").map { it.text.strip }
    assert_select "[autofocus]", count: 0
  end

  test "the log has no authorization code" do
    OmniAuth.config.mock_auth[:oidc] = auth_hash(subject: "one", email: "one@example.com")

    log = capture_log { get "/auth/oidc/callback?code=a-secret-code&state=a-state" }

    assert_match "/auth/oidc/callback", log
    assert_no_match "a-secret-code", log
  end

  private
    def sign_in_with_sso(subject:, email:, email_verified: true)
      OmniAuth.config.mock_auth[:oidc] = auth_hash(subject:, email:, email_verified:)

      post "/auth/oidc"
      assert_redirected_to "http://www.example.com/auth/oidc/callback"
      follow_redirect!
    end

    def auth_hash(subject:, email:, email_verified: true)
      OmniAuth::AuthHash.new(provider: "oidc", uid: subject, info: { email:, email_verified: })
    end

    def assert_signed_in_as(email_address)
      get users_path
      assert_response :success
      assert_select ".shell-account", /\A#{Regexp.escape(email_address)}\b/
    end

    def assert_refused
      assert_redirected_to new_session_path
      assert_nil cookies[:session_id]
      assert_equal REFUSAL, flash[:alert]
    end
end
