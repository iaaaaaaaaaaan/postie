require "test_helper"
require "test_helpers/fake_identity_provider"
require "test_helpers/raw_server"

class OidcCodeFlowTest < ActionDispatch::IntegrationTest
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

  test "the first sign-in exchanges the code at the identity provider and links the user with the verified email address" do
    post "/auth/oidc"
    get URI(@provider.sign_in(response.location, sub: "jun", email: "no-password@example.com", email_verified: true)).request_uri

    assert_redirected_to root_path
    assert_equal [ "https://idp.example.com", "jun" ], users(:no_password).reload.values_at(:oidc_issuer, :oidc_subject)
    assert_equal 1, users(:no_password).sessions.count
  end

  test "the name that the identity provider sends in its tokens is the name that postie shows" do
    post "/auth/oidc"
    get URI(@provider.sign_in(response.location, sub: "jun", email: "no-password@example.com", email_verified: true, name: "Ada Lovelace")).request_uri
    2.times { follow_redirect! }

    assert_select ".shell-foot .shell-place-live", "Ada Lovelace"
  end

  test "an identity provider that sends no email_verified links the user" do
    post "/auth/oidc"
    get URI(@provider.sign_in(response.location, sub: "jun", email: "no-password@example.com")).request_uri

    assert_redirected_to root_path
    assert_equal "jun", users(:no_password).reload.oidc_subject
  end

  test "an identity provider that sends email_verified as the string false links no user" do
    post "/auth/oidc"
    get URI(@provider.sign_in(response.location, sub: "jun", email: "no-password@example.com", email_verified: "false")).request_uri

    assert_redirected_to new_session_path
    assert_nil users(:no_password).reload.oidc_subject
  end

  test "a sign-in lets other requests run while it waits for the identity provider, going there and coming back" do
    marks = 0
    env = { "puma.mark_as_io_bound" => -> { marks += 1 } }

    post "/auth/oidc", env: env
    assert_equal 1, marks

    back = @provider.sign_in(response.location, sub: "jun", email: "no-password@example.com")
    get URI(back).request_uri, env: env
    assert_equal 2, marks
  end

  test "an identity provider that never answers holds a sign-in for 5 seconds" do
    silent = RawServer.new { |client| client.readpartial(10_000) && sleep }
    post "/auth/oidc"
    back = URI(@provider.sign_in(response.location, sub: "jun", email: "no-password@example.com", email_verified: true)).request_uri

    @provider.token_url = "#{silent.url}/token"
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Timeout.timeout(9) { get back }

    assert_redirected_to %r{/auth/failure}
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :>=, 5
  ensure
    silent.stop
  end
end
