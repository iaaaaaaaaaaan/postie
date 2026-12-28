require "test_helper"

class ScimLoggingTest < ActionDispatch::IntegrationTest
  TOKEN = "a-scim-token"

  setup { Rails.configuration.x.scim.token = TOKEN }
  teardown { Rails.configuration.x.scim.token = nil }

  # Each email address has "hidden" in its local part, because the path of a request holds it percent-encoded.
  test "the log has no email address and no token from SCIM" do
    User.people.update_all(active_at_provider: true)
    user = users(:two)

    log = capture_log do
      get scim_users_path(filter: 'userName eq "Hidden.Filter@example.com"', startIndex: 1, count: 100), headers: scim_headers
      assert_response :ok

      post scim_users_path, params: { userName: "Hidden.Post@example.com", name: { givenName: "Hidden" }, password: "hidden" }.to_json, headers: scim_headers
      assert_response :created

      post scim_users_path, params: { userName: "Hidden.Post@example.com" }.to_json, headers: scim_headers
      assert_response :conflict

      put scim_user_path(user), params: { userName: "Hidden.Put@example.com", active: true }.to_json, headers: scim_headers
      assert_response :ok

      patch scim_user_path(user), params: { Operations: [ { op: "replace", path: "userName", value: "Hidden.Patch@example.com" } ] }.to_json, headers: scim_headers
      assert_response :ok

      post scim_users_path, params: +'{"userName":"Hidden.Malformed@example.com",', headers: scim_headers
      assert_response :bad_request

      post scim_users_path, params: "{\"userName\":\"Hidden.Encoding\xFF@example.com\"}".b, headers: scim_headers
      assert_response :bad_request

      get new_session_path
    end

    assert_match new_session_path, log
    assert_no_match(/hidden/i, log)
    assert_no_match TOKEN, log
  end

  private
    def scim_headers
      { "Authorization" => "Bearer #{TOKEN}", "Content-Type" => "application/scim+json" }
    end
end
