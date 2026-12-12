require "test_helper"

# The 12 requests of Okta's SCIM 2.0 spec test (Okta-SCIM-20-SPEC-Test.json, for Runscope), in their order, with
# the values of Okta's initial script. This port differs from Okta's file in these ways:
#
# - postie stores no names, so it does not check name.givenName and name.familyName.
# - postie stores the userName in lowercase, so it compares the userName without case.
# - postie has no groups, so the optional GET /Groups answers 404 instead of 200.
# - It sends the User-Agent of Okta's provisioning client instead of Runscope's.
class OktaScimSpecTest < ActionDispatch::IntegrationTest
  TOKEN = "a-scim-token"
  LIST_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:ListResponse"
  ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"

  INVALID_USER_EMAIL = "abcdefgh@example.com"
  RANDOM_USERNAME = "Runscope300Hfluaklab151@example.com"
  RANDOM_USERNAME_CAPS = RANDOM_USERNAME.upcase
  USER_ID_THAT_DOES_NOT_EXIST = "010101001010101011001010101011"

  setup { ENV["SCIM_TOKEN"] = TOKEN }
  teardown { ENV.delete("SCIM_TOKEN") }

  test "Okta's SCIM 2.0 spec test" do
    # Required Test: Test Users endpoint
    body = okta_get "/scim/v2/Users", { count: 1, startIndex: 1 }
    assert_response :ok
    assert_not_empty body["Resources"]
    assert_includes body["schemas"], LIST_SCHEMA
    body.values_at("itemsPerPage", "startIndex", "totalResults").each { |number| assert_kind_of Integer, number }
    user = body["Resources"][0]
    assert user["id"].present? && user["userName"].present? && user["emails"][0]["value"].present?
    assert_includes [ true, false ], user["active"]
    isv_user_id = user["id"]

    # Required Test: Get Users/{{id}}
    body = okta_get "/scim/v2/Users/#{isv_user_id}"
    assert_response :ok
    assert body["userName"].present? && body["emails"][0]["value"].present?
    assert_includes [ true, false ], body["active"]
    assert_equal isv_user_id, body["id"]

    # Required Test: Test invalid User by username
    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{INVALID_USER_EMAIL}") }
    assert_response :ok
    assert_includes body["schemas"], LIST_SCHEMA
    assert_equal 0, body["totalResults"]

    # Required Test: Test invalid User by ID
    body = okta_get "/scim/v2/Users/#{USER_ID_THAT_DOES_NOT_EXIST}"
    assert_response :not_found
    assert body["detail"].present?
    assert_includes body["schemas"], ERROR_SCHEMA

    # Required Test: Make sure random user doesn't exist
    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME}") }
    assert_response :ok
    assert_equal 0, body["totalResults"]
    assert_includes body["schemas"], LIST_SCHEMA

    # Required Test: Create Okta user with realistic values
    body = okta_post_user emails: [ { primary: true, value: RANDOM_USERNAME, type: "work" } ]
    assert_response :created
    assert_equal true, body["active"]
    assert body["id"].present?
    assert_includes body["schemas"], "urn:ietf:params:scim:schemas:core:2.0:User"
    assert body["userName"].casecmp?(RANDOM_USERNAME)
    id_user_one = body["id"]

    # Required Test: Verify that user was created
    body = okta_get "/scim/v2/Users/#{id_user_one}"
    assert_response :ok
    assert body["userName"].casecmp?(RANDOM_USERNAME)

    # Required Test: Expect failure when recreating user with same values
    okta_post_user emails: [ { primary: true, value: RANDOM_USERNAME, type: "work" } ]
    assert_response :conflict

    # Required Test: Username Case Sensitivity Check
    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME_CAPS}") }
    assert_response :ok
    assert_equal [ id_user_one ], body["Resources"].pluck("id")

    # Optional Test: Verify Groups endpoint
    body = okta_get "/scim/v2/Groups"
    assert_response :not_found
    assert_includes body["schemas"], ERROR_SCHEMA

    # Required Test: Check status 401
    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME_CAPS}") }, authorization: "non-token"
    assert_response :unauthorized
    assert body["detail"].present?
    assert_equal "401", body["status"]
    assert_includes body["schemas"], ERROR_SCHEMA

    # Required Test: Check status 404
    body = okta_get "/scim/v2/Users/00919288221112222"
    assert_response :not_found
    assert body["detail"].present?
    assert_equal "404", body["status"]
    assert_includes body["schemas"], ERROR_SCHEMA
  end

  private
    def okta_get(path, params = {}, authorization: "Bearer #{TOKEN}")
      get path, params:, headers: {
        "Accept-Charset" => "utf-8",
        "Content-Type" => "application/scim+json; charset=utf-8",
        "Accept" => "application/scim+json",
        "Authorization" => authorization,
        "User-Agent" => "Okta SCIM Client 1.0.0"
      }
      response.parsed_body
    end

    def okta_post_user(emails:)
      body = {
        schemas: [ "urn:ietf:params:scim:schemas:core:2.0:User" ],
        userName: RANDOM_USERNAME,
        name: { givenName: "Runscope300", familyName: "Hfluaklab151" },
        emails:,
        displayName: "Runscope300 Hfluaklab151",
        active: true
      }
      post "/scim/v2/Users", params: body.to_json, headers: {
        "Content-Type" => "application/json",
        "Authorization" => "Bearer #{TOKEN}",
        "Accept" => "application/scim+json; charset=utf-8",
        "User-Agent" => "Okta SCIM Client 1.0.0"
      }
      response.parsed_body
    end
end
