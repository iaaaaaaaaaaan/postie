require "test_helper"
require "test_helpers/fake_identity_provider"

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
end
