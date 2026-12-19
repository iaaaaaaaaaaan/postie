require "test_helper"

class Destinations::AccessTokensControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "postie shows a new token on the next page, and never again" do
    post destinations_path, params: { kind: "agent", destination: { name: "Release bot", acts_as: "" } }
    agent = Destination::Agent.sole
    assert_redirected_to edit_destination_path(agent)
    first = token_on_the_next_page
    assert_equal agent, Destination::Agent.signed_in_with(first)

    get edit_destination_path(agent)
    assert_no_match "pmcp_", response.body
    assert_select "code", mcp_url

    patch destination_access_token_path(agent)
    assert_redirected_to edit_destination_path(agent)
    second = token_on_the_next_page
    assert_nil Destination::Agent.signed_in_with(first)
    assert_equal agent, Destination::Agent.signed_in_with(second)
  end

  test "no other kind has one" do
    patch destination_access_token_path(destinations(:deploys))

    assert_response :not_found
    assert_nil destinations(:deploys).reload.access_token_digest
  end

  test "the page that shows a token stays out of every cache" do
    post destinations_path, params: { kind: "agent", destination: { name: "Release bot" } }
    follow_redirect!

    assert_match "no-store", response.headers["cache-control"]
  end

  private
    def token_on_the_next_page
      follow_redirect!
      assert_select "[data-turbo-temporary] code", /\Apmcp_\w{40}\z/
      css_select("[data-turbo-temporary] code").text
    end
end
