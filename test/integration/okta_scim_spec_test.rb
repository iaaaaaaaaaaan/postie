require "test_helper"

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
    body = okta_get "/scim/v2/Users", { count: 1, startIndex: 1 }
    assert_response :ok
    assert_not_empty body["Resources"]
    assert_includes body["schemas"], LIST_SCHEMA
    body.values_at("itemsPerPage", "startIndex", "totalResults").each { |number| assert_kind_of Integer, number }
    user = body["Resources"][0]
    assert user["id"].present? && user["userName"].present? && user["emails"][0]["value"].present?
    assert_includes [ true, false ], user["active"]
    isv_user_id = user["id"]

    body = okta_get "/scim/v2/Users/#{isv_user_id}"
    assert_response :ok
    assert body["userName"].present? && body["emails"][0]["value"].present?
    assert_includes [ true, false ], body["active"]
    assert_equal isv_user_id, body["id"]

    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{INVALID_USER_EMAIL}") }
    assert_response :ok
    assert_includes body["schemas"], LIST_SCHEMA
    assert_equal 0, body["totalResults"]

    body = okta_get "/scim/v2/Users/#{USER_ID_THAT_DOES_NOT_EXIST}"
    assert_response :not_found
    assert body["detail"].present?
    assert_includes body["schemas"], ERROR_SCHEMA

    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME}") }
    assert_response :ok
    assert_equal 0, body["totalResults"]
    assert_includes body["schemas"], LIST_SCHEMA

    body = okta_post_user emails: [ { primary: true, value: RANDOM_USERNAME, type: "work" } ]
    assert_response :created
    assert_equal true, body["active"]
    assert body["id"].present?
    assert_includes body["schemas"], "urn:ietf:params:scim:schemas:core:2.0:User"
    assert body["userName"].casecmp?(RANDOM_USERNAME)
    id_user_one = body["id"]

    body = okta_get "/scim/v2/Users/#{id_user_one}"
    assert_response :ok
    assert body["userName"].casecmp?(RANDOM_USERNAME)

    okta_post_user emails: [ { primary: true, value: RANDOM_USERNAME, type: "work" } ]
    assert_response :conflict

    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME_CAPS}") }
    assert_response :ok
    assert_equal [ id_user_one ], body["Resources"].pluck("id")

    body = okta_get "/scim/v2/Groups"
    assert_response :not_found
    assert_includes body["schemas"], ERROR_SCHEMA

    body = okta_get "/scim/v2/Users", { filter: %(userName eq "#{RANDOM_USERNAME_CAPS}") }, authorization: "non-token"
    assert_response :unauthorized
    assert body["detail"].present?
    assert_equal "401", body["status"]
    assert_includes body["schemas"], ERROR_SCHEMA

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
