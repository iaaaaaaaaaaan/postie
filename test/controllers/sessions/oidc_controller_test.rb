require "test_helper"

class Sessions::OidcControllerTest < ActionDispatch::IntegrationTest
  REFUSAL = "Your SSO account has no access to Postie. Ask the owner of Postie to let you in."
  NOT_YET = "Your identity provider has not told Postie of you yet. Try again later."
  OWNER = "The owner of Postie signs in with a password, and not with SSO."

  teardown { OmniAuth.config.mock_auth[:oidc] = nil }

  { "email_verified true" => true, "email_verified as the string true" => "true", "no email_verified" => nil }.each do |claim, email_verified|
    test "the first sign-in links the user by email address with #{claim}" do
      sign_in_with_sso(subject: "jun", email: "No-Password@Example.com", email_verified:)

      assert_redirected_to root_path
      assert_signed_in_as "no-password@example.com"
      assert_equal [ "https://idp.example.com", "jun" ], users(:no_password).reload.values_at(:oidc_issuer, :oidc_subject)
    end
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
    sign_in_with_sso subject: "two", email: "two@example.com"

    assert_redirected_to users_url
  end

  {
    "an email address that is not verified" => [ "no-password@example.com", false ],
    "an email address that is not verified, as a string" => [ "no-password@example.com", "false" ],
    "an unknown email address that is not verified" => [ "missing@example.com", false ],
    "no email address" => [ nil, true ],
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

  test "whoever comes for the first time gets an account, and waits until somebody adds them to a project" do
    sign_in_with_sso subject: "luis", email: "Luis@example.com", name: "Luis Ortega"

    assert_redirected_to root_path
    luis = User.find_by!(email_address: "luis@example.com")
    assert_equal [ "https://idp.example.com", "luis", nil ], luis.attributes.values_at("oidc_issuer", "oidc_subject", "password_digest")
    assert_equal [ luis ], User.waiting
    assert_equal [ "SSO added the user Luis Ortega" ], Change.where(subject: luis).map(&:sentence)

    follow_redirect!
    assert_select "h1", "Waiting for access"
    luis.memberships.create!(project: projects(:main))
    get root_path
    assert_redirected_to wire_path
  end

  test "with SCIM on, sign-in refuses whom the identity provider has not told postie of, also with an account of before" do
    users(:no_password).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "jun")
    people = { "luis" => "luis@example.com", "jun" => "no-password@example.com", "two" => "two@example.com" }

    with_scim do
      people.each do |subject, email|
        assert_no_difference -> { User.count } do
          sign_in_with_sso(subject:, email:)
        end
        assert_refused NOT_YET
      end

      users(:no_password).provision(active: true)
      User.new.provision(email_address: "luis@example.com", active: true)
      people.first(2).each do |subject, email|
        sign_in_with_sso(subject:, email:)
        assert_redirected_to root_path
        delete session_path
      end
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

    assert_select "form[action='/auth/oidc'][method=post] button[data-turbo=false]", "Sign in with SSO"
    assert_equal [ "Sign in with SSO", "email_address", "password", "Sign in", "Forgot password?" ],
      css_select("main button, main input:not([type=hidden]), main a").map { it.text.strip.presence || it["name"] }
    assert_equal [ "Sign in with SSO" ], css_select(".button-primary").map { it.text.strip }
    assert_select "[autofocus]", count: 0
  end

  test "without SSO, the sign-in page leads with the password" do
    without_sso { get new_session_path }

    assert_equal [ "Sign in" ], css_select(".button-primary").map { it.text.strip }
  end

  test "the owner is outside SSO: no sign-in finds it by its address, or by a subject that it had" do
    sign_in_with_sso subject: "kim", email: "one@example.com"
    assert_refused OWNER
    assert_nil users(:one).reload.oidc_subject

    users(:one).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "kim")
    with_scim { sign_in_with_sso subject: "kim", email: "one@example.com" }
    assert_refused OWNER
  end

  test "whoever comes with an address that is not verified learns nothing about it" do
    [ "one@example.com", "missing@example.com" ].product([ false, "false" ]).each do |email, email_verified|
      sign_in_with_sso(subject: "kim", email:, email_verified:)
      assert_refused

      with_scim { sign_in_with_sso(subject: "kim", email:, email_verified:) }
      assert_refused
    end
  end

  test "with SCIM on, whom the owner deactivated is told to ask the owner" do
    users(:deactivated).provision(active: true)

    with_scim { sign_in_with_sso subject: "jun", email: "deactivated@example.com" }

    assert_refused
  end

  test "a sign-in with SSO takes the password away, and every password link with it" do
    token = users(:two).password_reset_token

    sign_in_with_sso subject: "two", email: "two@example.com"

    assert_redirected_to root_path
    assert_nil users(:two).reload.password_digest
    assert_nil User.find_by_password_reset_token(token)
    assert_equal "two@example.com", Change.where(subject: users(:two)).last.actor_name
  end

  test "each sign-in takes the name that the identity provider sends, and a sign-in without one keeps it" do
    sign_in_with_sso subject: "two", email: "two@example.com", name: "Grace Hopper"
    assert_signed_in_as "Grace Hopper"
    assert_select ".list-item", text: /\A\s*Grace Hopper\s+two@example\.com\s*\z/
    assert_equal "Grace Hopper", Change.where(subject: users(:two)).last.actor_name

    [ nil, " " ].each do |name|
      delete session_path
      sign_in_with_sso(subject: "two", email: "two@example.com", name:)
      assert_signed_in_as "Grace Hopper"
    end

    delete session_path
    sign_in_with_sso subject: "two", email: "two@example.com", name: "Grace Brewster Hopper"
    assert_signed_in_as "Grace Brewster Hopper"
  end

  test "a sign-in with SSO makes a session that says so" do
    sign_in_with_sso subject: "two", email: "two@example.com"

    assert_equal [ "sso" ], users(:two).sessions.pluck(:signed_in_with)
  end

  test "the address for the dashboard of the identity provider shows the button for SSO, with its token" do
    with_forgery_protection { get "/auth/oidc/initiate", params: { iss: "https://idp.example.com" } }

    assert_response :success
    assert_select "form[action='/auth/oidc'][method=post]" do
      assert_select "input[name=authenticity_token]"
      assert_select "button[data-turbo=false]", "Sign in with SSO"
    end
  end

  test "the address for the dashboard sends a link from another identity provider to the sign-in page" do
    [ "https://other.example.com", "https://idp.example.com/another-issuer", "https://idp.example.com/" ].each do |iss|
      get "/auth/oidc/initiate", params: { iss: }

      assert_redirected_to new_session_path
      assert_equal "That link is from an identity provider that Postie does not use.", flash[:alert]
    end
  end

  test "the address for the dashboard keeps the session of a signed-in user" do
    sign_in_as users(:two)

    assert_no_difference -> { Session.count } do
      get "/auth/oidc/initiate", params: { iss: "https://idp.example.com" }
    end
    assert_redirected_to root_path
  end

  test "the log has no authorization code" do
    OmniAuth.config.mock_auth[:oidc] = auth_hash(subject: "two", email: "two@example.com")

    log = capture_log { get "/auth/oidc/callback?code=a-secret-code&state=a-state" }

    assert_match "/auth/oidc/callback", log
    assert_no_match "a-secret-code", log
  end

  private
    def sign_in_with_sso(subject:, email:, email_verified: true, name: nil)
      OmniAuth.config.mock_auth[:oidc] = auth_hash(subject:, email:, email_verified:, name:)

      post "/auth/oidc"
      assert_redirected_to "http://www.example.com/auth/oidc/callback"
      follow_redirect!
    end

    def auth_hash(subject:, email:, email_verified: true, name: nil)
      OmniAuth::AuthHash.new(provider: "oidc", uid: subject, info: { email:, email_verified:, name: }.compact)
    end

    def assert_signed_in_as(email_address)
      get users_path
      assert_response :success
      assert_select ".shell-foot .shell-place-live", email_address
    end

    def assert_refused(words = REFUSAL)
      assert_redirected_to new_session_path
      assert_nil cookies[:session_id]
      assert_equal words, flash[:alert]
    end
end
