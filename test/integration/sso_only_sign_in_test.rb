require "test_helper"
require "test_helpers/fake_identity_provider"

# With SSO on, the owner alone signs in with a password. Everyone else signs in at the identity provider, here a fake one
# on 127.0.0.1 that goes through the whole code flow.
class SsoOnlySignInTest < ActionDispatch::IntegrationTest
  REFUSAL = "Your SSO account has no access to Postie. Ask the owner of Postie to add you."

  setup do
    OmniAuth.config.test_mode = false
    @provider = FakeIdentityProvider.new(**Rails.configuration.x.oidc)
    @discovery_cache, SWD.cache = SWD.cache, @provider
  end

  teardown do
    SWD.cache = @discovery_cache
    @provider.stop
    OmniAuth.config.test_mode = true
  end

  test "a person signs in with SSO, and from then on their password, its links and its sessions work no more" do
    person = users(:two)
    token = person.password_reset_token
    cookies["session_id"] = signed_session(person.sessions.create!(signed_in_with: :password))

    get users_path
    assert_redirected_to new_session_path

    sign_in_with_sso sub: "two", email: "two@example.com"
    assert_redirected_to users_url
    assert_equal 1, person.sessions.sso.count
    assert_nil person.reload.password_digest

    delete session_path
    post session_path, params: { email_address: "two@example.com", password: "password" }
    assert_equal "Try another email address or password.", flash[:alert]
    get edit_password_path(token)
    assert_redirected_to new_password_path
  end

  test "the owner signs in with the password alone, and each sign-in mails the owner's address" do
    sign_in_with_sso sub: "one", email: "one@example.com"
    assert_redirected_to new_session_path
    assert_equal REFUSAL, flash[:alert]
    assert_nil users(:one).reload.oidc_subject

    mail = capture_emails { post session_path, params: { email_address: "one@example.com", password: "password" } }.sole

    assert_redirected_to root_path
    assert_equal [ "one@example.com" ], mail.to
    assert_equal [ "password" ], users(:one).sessions.pluck(:signed_in_with)
  end

  test "with SSO on, every way to a password is closed to everyone but the owner" do
    post session_path, params: { email_address: "two@example.com", password: "password" }
    assert_redirected_to new_session_path
    assert_equal "Try another email address or password.", flash[:alert]

    [ "two@example.com", "missing@example.com" ].each do |email_address|
      assert_no_emails { post passwords_path, params: { email_address: } }
      assert_equal "Password link sent (if a user with that email address exists).", flash[:notice]
    end
    assert_emails(1) { post passwords_path, params: { email_address: "one@example.com" } }

    token = users(:two).password_reset_token
    assert_no_changes -> { users(:two).reload.password_digest } do
      get edit_password_path(token)
      assert_redirected_to new_session_path
      assert_equal "You sign in with SSO now, so this password link works no more.", flash[:alert]

      put password_path(token), params: { user: { password: "a stolen password", password_confirmation: "a stolen password" } }
      assert_redirected_to new_session_path
    end

    sign_in_as users(:one)
    assert_no_emails { post users_path, params: { user: { email_address: "new@example.com" } } }
    assert_equal "Added new@example.com.", flash[:notice]
  end

  test "the address for the dashboard of the identity provider leads a person to the root, signed in with SSO" do
    get "/auth/oidc/initiate", params: { iss: Rails.configuration.x.oidc.issuer }
    post css_select("main form").sole["action"]
    get URI(@provider.sign_in(response.location, sub: "two", email: "two@example.com", email_verified: true)).request_uri

    assert_redirected_to root_url
    assert_equal 1, users(:two).sessions.sso.count
  end

  test "with SSO off later, a person who lost the password to SSO sets a new one with the reset mail" do
    sign_in_with_sso sub: "two", email: "two@example.com"
    delete session_path
    assert_nil users(:two).reload.password_digest

    without_sso do
      mail = capture_emails { post passwords_path, params: { email_address: "two@example.com" } }.sole
      put password_path(mail.text_part.decoded[%r{/passwords/(\S+)/edit}, 1]), params: { user: { password: "a new password", password_confirmation: "a new password" } }
      assert_equal "Password has been set.", flash[:notice]
      post session_path, params: { email_address: "two@example.com", password: "a new password" }
    end

    assert_redirected_to root_path
  end

  private
    def sign_in_with_sso(**claims)
      post "/auth/oidc"
      get URI(@provider.sign_in(response.location, email_verified: true, **claims)).request_uri
    end

    def signed_session(session)
      ActionDispatch::TestRequest.create.cookie_jar.tap { it.signed[:session_id] = session.id }[:session_id]
    end
end
