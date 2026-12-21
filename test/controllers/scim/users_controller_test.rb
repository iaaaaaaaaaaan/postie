require "test_helper"

class Scim::UsersControllerTest < ActionDispatch::IntegrationTest
  TOKEN = "a-scim-token"
  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
  PATCH_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

  OKTA_USER = {
    schemas: [ USER_SCHEMA ],
    userName: "Test.User@example.com",
    name: { givenName: "Test", familyName: "User" },
    emails: [ { primary: true, value: "Test.User@example.com", type: "work" } ],
    displayName: "Test User",
    locale: "en-US",
    externalId: "00ujl29u0le5T6Aj10h7",
    groups: [],
    password: "1mz050nq",
    active: true
  }

  setup { Rails.configuration.x.scim.token = TOKEN }
  teardown { Rails.configuration.x.scim.token = nil }

  test "Okta creates a user, and postie keeps only the userName and active" do
    freeze_time

    body = nil
    assert_no_enqueued_emails { body = scim :post, scim_users_path, OKTA_USER }

    assert_response :created
    user = User.find(body["id"])
    assert_equal "http://www.example.com/scim/v2/Users/#{user.id}", response.location
    assert_equal({
      "schemas" => [ USER_SCHEMA ],
      "id" => user.id.to_s,
      "userName" => "test.user@example.com",
      "active" => true,
      "emails" => [ { "value" => "test.user@example.com", "primary" => true, "type" => "work" } ],
      "meta" => { "resourceType" => "User", "created" => Time.current.as_json, "lastModified" => Time.current.as_json, "location" => response.location }
    }, body)
    assert_equal [ "test.user@example.com", nil, nil ], [ user.email_address, user.deactivated_at, user.password_digest ]
  end

  test "a user can be created deactivated" do
    body = scim :post, scim_users_path, { userName: "new@example.com", active: false }

    assert_response :created
    assert_equal false, body["active"]
    assert User.find_by!(email_address: "new@example.com").deactivated_at?
  end

  test "requests and answers are SCIM JSON, and plain JSON works too" do
    id = users(:two).id

    scim :post, scim_users_path, { userName: "json@example.com" }, as: :json
    assert_response :created
    assert_equal "application/scim+json", response.media_type

    scim :put, scim_user_path(id), { userName: "two@example.com", active: false }, as: :json
    assert_response :ok
    assert_equal "application/scim+json", response.media_type

    scim :patch, scim_user_path(id), patch_op({ op: "replace", value: { active: true } }), as: :json
    assert_response :ok
    assert_equal "application/scim+json", response.media_type
    assert_not users(:two).reload.deactivated_at?
  end

  test "a body in another format is refused" do
    process :post, scim_users_path, params: { userName: "form@example.com" }, headers: okta_headers

    assert_scim_error :unsupported_media_type
    assert_not User.exists?(email_address: "form@example.com")
  end

  [ +'{"userName":', "{\"userName\":\"caf\xE9@example.com\"}".b ].each do |body|
    test "the body #{body.inspect} is refused" do
      process :post, scim_users_path, params: body, headers: okta_headers.merge("Content-Type" => "application/scim+json")

      assert_scim_error :bad_request, "invalidSyntax"
    end
  end

  test "a body that is not an object is refused" do
    [ [ :post, scim_users_path ], [ :patch, scim_user_path(users(:two)) ] ].each do |verb, path|
      scim verb, path, [ { userName: "list@example.com" } ]

      assert_scim_error :bad_request, "invalidSyntax"
    end
  end

  test "a query that is not UTF-8 is refused" do
    scim :get, "/scim/v2/Users?filter=%FF"

    assert_response :bad_request
  end

  test "a userName that another user has, in any case, is a conflict" do
    [ users(:two), users(:deactivated) ].each do |user|
      assert_no_difference -> { User.count } do
        scim :post, scim_users_path, { userName: user.email_address.upcase }
      end

      assert_scim_error :conflict, "uniqueness"
    end
  end

  {
    "no userName" => {},
    "a userName that is not an email address" => { userName: "new" },
    "a userName that is not a string" => { userName: [ "new@example.com" ] },
    "a NUL character in the userName" => { userName: "new\u0000@example.com" },
    "an active that is not a boolean" => { userName: "new@example.com", active: "false" }
  }.each do |problem, user|
    test "a user with #{problem} is refused" do
      assert_no_difference -> { User.count } do
        scim :post, scim_users_path, user
      end

      assert_scim_error :bad_request, "invalidValue"
    end
  end

  test "a user is found by id, also when deactivated" do
    user = users(:deactivated)

    body = scim :get, scim_user_path(user)

    assert_response :ok
    assert_equal [ user.id.to_s, "deactivated@example.com", false ], body.values_at("id", "userName", "active")
  end

  test "the owner is outside SCIM: no list has it, and no request reaches it" do
    owner = users(:one)

    assert_not_includes scim(:get, scim_users_path)["Resources"].pluck("id"), owner.id.to_s
    assert_equal 0, scim(:get, scim_users_path(filter: 'userName eq "one@example.com"'))["totalResults"]

    assert_no_changes -> { owner.reload.attributes } do
      scim :get, scim_user_path(owner)
      assert_scim_error :not_found
      scim :put, scim_user_path(owner), { userName: "one@example.com", active: false }
      assert_scim_error :not_found
      scim :patch, scim_user_path(owner), patch_op({ op: "replace", value: { active: false } })
      assert_scim_error :not_found
      scim :delete, scim_user_path(owner)
      assert_scim_error :not_found
    end
  end

  test "neither a new user nor a rename takes the address of the owner" do
    scim :post, scim_users_path, { userName: "ONE@example.com" }
    assert_scim_error :conflict, "uniqueness"

    scim :put, scim_user_path(users(:two)), { userName: "one@example.com" }
    assert_scim_error :conflict, "uniqueness"

    assert_equal [ [ "one@example.com", true ], [ "two@example.com", false ] ], User.where(id: [ users(:one), users(:two) ]).order(:email_address).pluck(:email_address, :owner)
  end

  test "an id that no user has is not found" do
    id = users(:two).id

    [ 0, "0#{id}", "#{id}abc", "#{id}.json", 10**30, "999999999" ].each do |unknown|
      scim :get, "/scim/v2/Users/#{unknown}"

      assert_scim_error :not_found
    end
  end

  test "the filter finds a userName in any case, also when deactivated" do
    body = scim :get, scim_users_path(filter: 'userName eq "Deactivated@Example.com"', startIndex: 1, count: 100)

    assert_response :ok
    assert_equal [ 1, 1, 1 ], body.values_at("totalResults", "startIndex", "itemsPerPage")
    assert_equal [ users(:deactivated).id.to_s ], body["Resources"].pluck("id")
  end

  test "the filter finds no unknown userName" do
    body = scim :get, scim_users_path(filter: 'userName eq "unknown@example.com"', startIndex: 1, count: 100)

    assert_response :ok
    assert_equal({ "schemas" => [ "urn:ietf:params:scim:api:messages:2.0:ListResponse" ], "totalResults" => 0, "startIndex" => 1, "itemsPerPage" => 0, "Resources" => [] }, body)
  end

  test "the filter finds a user in the form that authentik sends after a conflict" do
    user = User.create!(email_address: "admin@example.com")
    scim :post, scim_users_path, { userName: "admin@example.com", active: true }
    assert_scim_error :conflict, "uniqueness"

    body = scim :get, "/scim/v2/Users?filter=userName+eq+%22admin%40example.com%22"

    assert_response :ok
    assert_equal [ 1, 1, 1 ], body.values_at("totalResults", "startIndex", "itemsPerPage")
    assert_equal [ user.id.to_s ], body["Resources"].pluck("id")
  end

  [ 'emails eq "one@example.com"', 'userName sw "one"', 'userName eq "one@example.com" and active eq true', "userName eq one@example.com" ].each do |filter|
    test "the filter #{filter} is refused" do
      scim :get, scim_users_path(filter:)

      assert_scim_error :bad_request, "invalidFilter"
    end
  end

  test "a filter with a NUL character is refused" do
    scim :get, scim_users_path(filter: %(userName eq "one\u0000@example.com"))

    assert_scim_error :bad_request, "invalidFilter"
  end

  test "pages list every user once, in order of id" do
    ids = User.where(owner: false).order(:id).ids.map(&:to_s)

    pages = (1..ids.size).step(3).map do |start_index|
      body = scim :get, scim_users_path(startIndex: start_index, count: 3)
      assert_equal [ ids.size, start_index ], body.values_at("totalResults", "startIndex")
      assert_equal body["Resources"].size, body["itemsPerPage"]
      body["Resources"].pluck("id")
    end

    assert_equal ids, pages.flatten
  end

  test "a page has from 0 to 100 users, and starts at 1 or later" do
    assert_equal User.where(owner: false).count, scim(:get, scim_users_path)["itemsPerPage"]
    assert_equal [ 1, 0, [] ], scim(:get, scim_users_path(startIndex: -5, count: -1)).values_at("startIndex", "itemsPerPage", "Resources")
    assert_equal [ 1, 1 ], scim(:get, scim_users_path(startIndex: "x", count: 1)).values_at("startIndex", "itemsPerPage")

    User.insert_all 101.times.map { |number| { email_address: "user#{number}@example.com" } }
    assert_equal 100, scim(:get, scim_users_path(count: 1000))["itemsPerPage"]
  end

  test "a startIndex past the last user answers an empty page" do
    people = User.where(owner: false).count

    [ people + 1, 10**21 ].each do |start_index|
      body = scim :get, scim_users_path(startIndex: start_index)

      assert_response :ok
      assert_equal [ people, 0, [] ], body.values_at("totalResults", "itemsPerPage", "Resources")
    end
  end

  test "a PUT of the whole user changes the email address" do
    user = users(:two)
    okta_user = scim(:get, scim_user_path(user)).merge("userName" => "Two.New@example.com", "name" => { "givenName" => "Two" })

    body = scim :put, scim_user_path(user), okta_user

    assert_response :ok
    assert_equal [ "two.new@example.com", true ], body.values_at("userName", "active")
    assert_equal "two.new@example.com", user.reload.email_address
  end

  test "a PUT with active false deactivates the user and ends their sessions, and a PUT with active true reactivates them" do
    user = users(:two)
    user.sessions.create!

    body = scim :put, scim_user_path(user), { userName: user.email_address, active: false }

    assert_response :ok
    assert_equal false, body["active"]
    assert user.reload.deactivated_at?
    assert_empty user.sessions

    body = scim :put, scim_user_path(user), { userName: user.email_address, active: true }

    assert_response :ok
    assert_equal true, body["active"]
    assert_not user.reload.deactivated_at?
  end

  test "a PUT without active leaves the user deactivated" do
    user = users(:deactivated)

    scim :put, scim_user_path(user), { userName: "deactivated.new@example.com" }

    assert_response :ok
    assert user.reload.deactivated_at?
    assert_equal "deactivated.new@example.com", user.email_address
  end

  test "a PUT that asks for the current state changes nothing" do
    user = users(:deactivated)

    assert_no_changes -> { user.reload.attributes } do
      scim :put, scim_user_path(user), { userName: "DEACTIVATED@example.com", active: false }
    end
    assert_response :ok
  end

  test "a PUT with a NUL character in the userName is refused" do
    assert_no_changes -> { users(:two).reload.attributes } do
      scim :put, scim_user_path(users(:two)), { userName: "two\u0000@example.com" }
    end

    assert_scim_error :bad_request, "invalidValue"
  end

  test "a PUT to the userName of another user is a conflict" do
    scim :put, scim_user_path(users(:two)), { userName: users(:no_password).email_address, active: true }

    assert_scim_error :conflict, "uniqueness"
    assert_equal "two@example.com", users(:two).reload.email_address
  end

  test "Okta's PATCH deactivates the user and ends their sessions, and reactivates them" do
    user = users(:two)
    user.sessions.create!

    body = scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: false } })

    assert_response :ok
    assert_equal [ user.id.to_s, false ], body.values_at("id", "active")
    assert user.reload.deactivated_at?
    assert_empty user.sessions

    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: true } })

    assert_response :ok
    assert_not user.reload.deactivated_at?
  end

  test "a repeated deactivation keeps the time of the first" do
    user = users(:two)
    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: false } })

    travel 1.hour do
      assert_no_changes -> { user.reload.attributes } do
        scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: false } })
        scim :put, scim_user_path(user), { userName: user.email_address, active: false }
        scim :delete, scim_user_path(user)
      end
    end
  end

  test "a DELETE deactivates the user and ends their sessions, and keeps the user" do
    user = users(:two)
    user.sessions.create!

    scim :delete, scim_user_path(user)

    assert_response :no_content
    assert_empty response.body
    assert user.reload.deactivated_at?
    assert_empty user.sessions
    assert_equal false, scim(:get, scim_user_path(user))["active"]
  end

  test "a repeated DELETE answers 204" do
    user = users(:two)

    2.times do
      scim :delete, scim_user_path(user)

      assert_response :no_content
    end
    assert user.reload.deactivated_at?
  end

  test "a DELETE of an id that no user has is not found" do
    scim :delete, "/scim/v2/Users/999999999"

    assert_scim_error :not_found
  end

  test "a PUT with active true reactivates a user after a DELETE" do
    user = users(:two)
    scim :delete, scim_user_path(user)

    body = scim :put, scim_user_path(user), { userName: user.email_address, active: true }

    assert_response :ok
    assert_equal true, body["active"]
    assert_not user.reload.deactivated_at?
  end

  test "a PATCH can name the attribute in a path" do
    user = users(:two)

    scim :patch, scim_user_path(user), patch_op({ op: "Replace", path: "active", value: false }, { op: "replace", path: "userName", value: "One.Path@example.com" })

    assert_response :ok
    assert user.reload.deactivated_at?
    assert_equal "one.path@example.com", user.email_address
  end

  test "a PATCH path can start with the schema of a User, in any case" do
    user = users(:two)

    scim :patch, scim_user_path(user), patch_op(
      { op: "replace", path: "#{USER_SCHEMA}:active", value: false },
      { op: "replace", path: "#{USER_SCHEMA.upcase}:USERNAME", value: "One.Schema@example.com" }
    )

    assert_response :ok
    assert user.reload.deactivated_at?
    assert_equal "one.schema@example.com", user.email_address
  end

  test "a PATCH changes the userName in Okta's form" do
    user = users(:two)

    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { userName: "one.value@example.com" } })

    assert_response :ok
    assert_equal "one.value@example.com", user.reload.email_address
  end

  test "a PATCH of attributes that postie does not keep changes nothing" do
    user = users(:two)
    # The paths of RFC 7644 Figure 8 and section 3.10, and others that name no attribute that postie keeps.
    paths = [
      "members", "name.familyName", 'addresses[type eq "work"]',
      'members[value eq "2819c223-7f76-453a-919d-413861904646"]', 'members[value eq "2819c223-7f76-453a-919d-413861904646"].displayName',
      "#{USER_SCHEMA}:name.givenName", "urn:ietf:params:scim:schemas:exampleCo:2.0:hr:age",
      "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User:active", "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User:manager.$ref",
      'emails[type eq "work"].value', "activ"
    ]

    assert_no_changes -> { user.reload.attributes } do
      scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { password: "new password" } }, *paths.map { { op: "replace", path: it, value: false } })
    end
    assert_response :ok
  end

  {
    "no operations" => { schemas: [ PATCH_SCHEMA ] },
    "an operation that is not a replace" => { schemas: [ PATCH_SCHEMA ], Operations: [ { op: "remove", path: "active" } ] },
    "a value that is not an object" => { schemas: [ PATCH_SCHEMA ], Operations: [ { op: "replace", value: false } ] }
  }.each do |problem, patch|
    test "a PATCH with #{problem} is refused" do
      assert_no_changes -> { users(:two).reload.attributes } do
        scim :patch, scim_user_path(users(:two)), patch
      end

      assert_scim_error :bad_request, "invalidSyntax"
    end
  end

  [ 5, true, [ "active" ], { "active" => true }, "/active", "", "active ", "1active", "active.", "emails[" ].each do |path|
    test "a PATCH with the path #{path.inspect} is refused and changes nothing" do
      assert_no_changes -> { users(:two).reload.attributes } do
        scim :patch, scim_user_path(users(:two)), patch_op({ op: "replace", value: { active: false } }, { op: "replace", path:, value: false })
      end

      assert_scim_error :bad_request, "invalidPath"
    end
  end

  test "a PATCH with an active that is not a boolean is refused" do
    scim :patch, scim_user_path(users(:two)), patch_op({ op: "replace", value: { active: "False" } })

    assert_scim_error :bad_request, "invalidValue"
    assert_not users(:two).reload.deactivated_at?
  end

  {
    "a value object" => { op: "replace", value: { userName: "two\u0000@example.com" } },
    "a path" => { op: "replace", path: "userName", value: "one\u0000@example.com" }
  }.each do |form, operation|
    test "a NUL character in the userName of a PATCH with #{form} is refused" do
      assert_no_changes -> { users(:two).reload.attributes } do
        scim :patch, scim_user_path(users(:two)), patch_op(operation)
      end

      assert_scim_error :bad_request, "invalidValue"
    end
  end

  test "deactivation ends a session that is open, and stops sign-in" do
    user = users(:two)
    sign_in_as user
    get users_path
    assert_response :ok

    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: false } })
    get users_path
    assert_redirected_to new_session_path

    without_sso { post session_path, params: { email_address: user.email_address, password: "password" } }
    assert_redirected_to new_session_path
    assert_equal "Try another email address or password.", flash[:alert]
  end

  {
    "no token" => {},
    "a wrong token" => { "Authorization" => "Bearer wrong" },
    "a token without Bearer" => { "Authorization" => TOKEN },
    "Okta's spec test" => { "Authorization" => "non-token" }
  }.each do |credentials, headers|
    test "a request with #{credentials} is refused" do
      assert_refused headers
    end
  end

  [ nil, "", " " ].each do |token|
    test "SCIM is off when its token is #{token.inspect}" do
      Rails.configuration.x.scim.token = token

      assert_refused "Authorization" => "Bearer #{token}"
    end
  end

  test "SCIM refuses other resources" do
    [ "/scim/v2", "/scim/v2/Schemas", "/scim/v2/ServiceProviderConfig.json", "/scim/v2/users", "/scim/v2/Users.json" ].each do |path|
      scim :get, path

      assert_scim_error :not_found
    end
  end

  test "SCIM refuses other methods" do
    { [ :post, scim_user_path(users(:two)) ] => "GET, PUT, PATCH, DELETE", [ :put, scim_users_path ] => "GET, POST", [ :delete, scim_users_path ] => "GET, POST" }.each do |(method, path), allowed|
      scim method, path

      assert_scim_error :method_not_allowed
      assert_equal allowed, response.headers["Allow"]
    end
  end

  private
    def okta_headers
      { "Authorization" => "Bearer #{TOKEN}", "User-Agent" => "Okta SCIM Client 1.0.0" }
    end

    def scim(method, path, body = nil, as: :scim)
      process method, path, params: body, headers: okta_headers, as: (as if body)
      response.parsed_body
    end

    def patch_op(*operations)
      { schemas: [ PATCH_SCHEMA ], Operations: operations }
    end

    def assert_scim_error(status, scim_type = nil)
      assert_response status
      assert_equal "application/scim+json", response.media_type
      body = response.parsed_body
      assert_equal [ [ ERROR_SCHEMA ], Rack::Utils.status_code(status).to_s, scim_type ], body.values_at("schemas", "status", "scimType")
      assert body["detail"].present?
    end

    def assert_refused(headers)
      [ [ :get, scim_users_path ], [ :post, scim_users_path ], [ :put, scim_user_path(users(:two)) ], [ :delete, scim_user_path(users(:two)) ], [ :get, "/scim/v2/Groups" ] ].each do |method, path|
        process method, path, params: { userName: "two.new@example.com", active: false }.to_json, headers: headers.merge("Content-Type" => "application/scim+json")

        assert_scim_error :unauthorized
        assert_equal "Bearer", response.headers["WWW-Authenticate"]
      end

      assert_equal [ "two@example.com", nil ], users(:two).reload.values_at(:email_address, :deactivated_at)
    end
end
