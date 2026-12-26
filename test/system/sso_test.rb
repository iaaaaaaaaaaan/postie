require "application_system_test_case"
require "test_helpers/fake_identity_provider"

# The browser goes to localhost for the provider and comes back to 127.0.0.1, so it leaves the site of postie as it does for a real one.
class SsoTest < ApplicationSystemTestCase
  class ProviderWithPage < FakeIdentityProvider
    def fetch(*) = super.tap { it.authorization_endpoint = "#{@url.sub("127.0.0.1", "localhost")}/authorize" }

    private
      def answer(env)
        return super unless env["PATH_INFO"] == "/authorize"

        back = URI(sign_in("/authorize?#{env["QUERY_STRING"]}", sub: "jun", email: "no-password@example.com", email_verified: true)).request_uri
        [ 200, { "content-type" => "text/html" }, [ %(<a href="#{CGI.escapeHTML(Capybara.current_session.server_url + back)}">Continue</a>) ] ]
      end
  end

  setup do
    OmniAuth.config.test_mode = false
    @provider = ProviderWithPage.new(**Rails.configuration.x.oidc)
    @discovery_cache, SWD.cache = SWD.cache, @provider
  end

  teardown do
    SWD.cache = @discovery_cache
    @provider.stop
    OmniAuth.config.test_mode = true
  end

  test "a person signs in at the provider from the button of the sign-in page" do
    visit new_session_path
    click_on "Sign in with SSO"
    click_on "Continue"
    assert_selector ".shell-foot", text: "no-password@example.com"
  end

  test "a person signs in at the provider from its dashboard" do
    visit "/auth/oidc/initiate"
    click_on "Continue"
    assert_selector ".shell-foot", text: "no-password@example.com"
  end
end
