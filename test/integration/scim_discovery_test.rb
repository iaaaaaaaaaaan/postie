require "test_helper"

class ScimDiscoveryTest < ActionDispatch::IntegrationTest
  TOKEN = "a-scim-token"

  setup { Rails.configuration.x.scim.token = TOKEN }
  teardown { Rails.configuration.x.scim.token = nil }

  test "ServiceProviderConfig tells what postie supports" do
    get "/scim/v2/ServiceProviderConfig", headers: authentik_headers

    assert_response :ok
    assert_equal "application/scim+json", response.media_type
    assert_equal({
      "schemas" => [ "urn:ietf:params:scim:schemas:core:2.0:ServiceProviderConfig" ],
      "patch" => { "supported" => true },
      "bulk" => { "supported" => false, "maxOperations" => 0, "maxPayloadSize" => 0 },
      "filter" => { "supported" => true, "maxResults" => 100 },
      "changePassword" => { "supported" => false },
      "sort" => { "supported" => false },
      "etag" => { "supported" => false },
      "authenticationSchemes" => [ { "type" => "oauthbearertoken", "name" => "Bearer token", "description" => "Send the token as Authorization: Bearer <token>." } ],
      "meta" => { "resourceType" => "ServiceProviderConfig", "location" => "http://www.example.com/scim/v2/ServiceProviderConfig" }
    }, response.parsed_body)
  end

  test "Groups is an empty list, on every page" do
    { "" => 1, "?startIndex=1&count=100" => 1, "?startIndex=101&count=100" => 101, "?startIndex=0&count=-1" => 1 }.each do |query, start_index|
      get "/scim/v2/Groups#{query}", headers: authentik_headers

      assert_response :ok
      assert_equal "application/scim+json", response.media_type
      assert_equal({ "schemas" => [ "urn:ietf:params:scim:api:messages:2.0:ListResponse" ], "totalResults" => 0, "startIndex" => start_index, "itemsPerPage" => 0, "Resources" => [] }, response.parsed_body)
    end
  end

  test "discovery needs the token" do
    [ "/scim/v2/ServiceProviderConfig", "/scim/v2/Groups" ].each do |path|
      get path, headers: authentik_headers.merge("Authorization" => "Bearer wrong")

      assert_scim_error :unauthorized
    end
  end

  test "every other method and path of Groups and ServiceProviderConfig is not found" do
    [ [ :post, "/scim/v2/Groups" ], [ :get, "/scim/v2/Groups/1" ], [ :put, "/scim/v2/Groups/1" ], [ :patch, "/scim/v2/Groups/1" ], [ :delete, "/scim/v2/Groups/1" ], [ :put, "/scim/v2/ServiceProviderConfig" ] ].each do |method, path|
      process method, path, params: { displayName: "postie-users" }.to_json, headers: authentik_headers

      assert_scim_error :not_found
    end
  end

  private
    def authentik_headers
      { "Authorization" => "Bearer #{TOKEN}", "Accept" => "application/scim+json", "Content-Type" => "application/scim+json", "User-Agent" => "authentik@2026.11.0" }
    end

    def assert_scim_error(status)
      assert_response status
      assert_equal "application/scim+json", response.media_type
      assert_equal [ [ "urn:ietf:params:scim:api:messages:2.0:Error" ], Rack::Utils.status_code(status).to_s ], response.parsed_body.values_at("schemas", "status")
    end
end
