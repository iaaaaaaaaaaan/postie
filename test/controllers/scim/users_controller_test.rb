require "test_helper"

class Scim::UsersControllerTest < ActionDispatch::IntegrationTest
  TOKEN = "a-scim-token"
  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
  PATCH_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

  # Attributes of the full user in RFC 7643 section 8.2, most of which postie does not keep.
  FULL_USER = {
    schemas: [ USER_SCHEMA ],
    externalId: "701984",
    userName: "BJensen@example.com",
    name: { givenName: "Barbara", familyName: "Jensen" },
    displayName: "Babs Jensen",
    emails: [ { value: "BJensen@example.com", type: "work", primary: true } ],
    locale: "en-US",
    active: true,
    password: "t1meMa$heen",
    groups: []
  }

  # The identity provider has told postie of everybody.
  setup do
    Rails.configuration.x.scim.token = TOKEN
    User.people.update_all(active_at_provider: true)
  end

  teardown { Rails.configuration.x.scim.token = nil }

  test "a POST creates a user, and postie keeps only the userName and active" do
    freeze_time

    body = nil
    assert_no_enqueued_emails { body = scim :post, scim_users_path, FULL_USER }

    assert_response :created
    user = User.find(body["id"])
    assert_equal "http://www.example.com/scim/v2/Users/#{user.id}", response.location
    assert_equal({
      "schemas" => [ USER_SCHEMA ],
      "id" => user.id.to_s,
      "userName" => "bjensen@example.com",
      "active" => true,
      "emails" => [ { "value" => "bjensen@example.com", "primary" => true, "type" => "work" } ],
      "meta" => { "resourceType" => "User", "created" => Time.current.as_json, "lastModified" => Time.current.as_json, "location" => response.location }
    }, body)
    assert_equal [ "bjensen@example.com", true, nil ], [ user.email_address, user.active?, user.password_digest ]
  end

  test "a new user is in no project, and waits for one only once they signed in" do
    scim :post, scim_users_path, { userName: "ada@example.com" }

    ada = User.find_by!(email_address: "ada@example.com")
    assert_empty ada.projects
    assert_empty User.waiting
    ada.sessions.create!(signed_in_with: :sso)
    assert_equal [ ada ], User.waiting
  end

  test "a user can be created deactivated, and the identity provider activates them later" do
    body = scim :post, scim_users_path, { userName: "new@example.com", active: false }

    assert_response :created
    assert_equal false, body["active"]
    user = User.find_by!(email_address: "new@example.com")
    assert_predicate user, :deactivated?

    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: true } })
    assert_predicate user.reload, :active?
    assert_equal "SCIM activated new@example.com", Change.last.sentence
  end

  test "an account of which the identity provider has not told is not there for it, until it adds that person" do
    user = users(:two)
    user.update_columns(active_at_provider: nil)

    assert_not_there user
    assert_no_difference -> { User.count } do
      body = scim :post, scim_users_path, { userName: "Two@example.com" }
      assert_response :created
      assert_equal [ user.id.to_s, true ], body.values_at("id", "active")
    end
    assert_predicate user.reload, :active?
    assert_equal [ projects(:main) ], user.projects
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
    assert_predicate users(:two).reload, :active?
  end

  test "a body in another format is refused" do
    process :post, scim_users_path, params: { userName: "form@example.com" }, headers: scim_headers

    assert_scim_error :unsupported_media_type
    assert_not User.exists?(email_address: "form@example.com")
  end

  [ +'{"userName":', "{\"userName\":\"caf\xE9@example.com\"}".b ].each do |body|
    test "the body #{body.inspect} is refused" do
      process :post, scim_users_path, params: body, headers: scim_headers.merge("Content-Type" => "application/scim+json")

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

  test "a userName that another user has, in any case, is a conflict, and changes nothing" do
    users(:deactivated).update_columns(active_at_provider: false)

    [ users(:two), users(:deactivated) ].each do |user|
      assert_no_changes -> { [ User.count, user.reload.attributes ] } do
        scim :post, scim_users_path, { userName: user.email_address.upcase, active: true }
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

    pages = (1..ids.size).map do |start_index|
      body = scim :get, scim_users_path(startIndex: start_index, count: 1)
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

    User.insert_all 101.times.map { |number| { email_address: "user#{number}@example.com", active_at_provider: true } }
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
    whole = scim(:get, scim_user_path(user)).merge("userName" => "Two.New@example.com", "name" => { "givenName" => "Two" })

    body = scim :put, scim_user_path(user), whole

    assert_response :ok
    assert_equal [ "two.new@example.com", true ], body.values_at("userName", "active")
    assert_equal "two.new@example.com", user.reload.email_address
  end

  test "a PUT with active false deactivates the user and ends their sessions, and one with active true brings them back" do
    user = users(:two)
    user.sessions.create!

    body = scim :put, scim_user_path(user), { userName: user.email_address, active: false }

    assert_response :ok
    assert_equal false, body["active"]
    assert_predicate user.reload, :deactivated?
    assert_empty user.sessions

    body = scim :put, scim_user_path(user), { userName: user.email_address, active: true }

    assert_response :ok
    assert_equal true, body["active"]
    assert_predicate user.reload, :active?
    assert_equal [ projects(:main) ], user.projects
  end

  test "the identity provider takes back nothing that the owner did, and the owner nothing that it did" do
    user = users(:deactivated)

    [ false, true ].each do |active|
      body = scim :put, scim_user_path(user), { userName: user.email_address, active: }
      assert_response :ok
      assert_equal active, body["active"], "its own word"
      assert_predicate user.reload, :deactivated?
    end

    scim :put, scim_user_path(user), { userName: user.email_address, active: false }
    user.reload.reactivate
    assert_predicate user.reload, :deactivated?

    user.deactivate
    scim :delete, scim_user_path(user)
    scim :post, scim_users_path, { userName: user.email_address, active: true }
    assert_response :created
    assert_predicate user.reload, :deactivated?, "also not as a new person"
  end

  test "a PUT without active leaves the user deactivated" do
    user = users(:two)
    user.provision(active: false)

    scim :put, scim_user_path(user), { userName: "two.new@example.com" }

    assert_response :ok
    assert_predicate user.reload, :deactivated?
    assert_equal "two.new@example.com", user.email_address
  end

  test "a PUT that asks for the current state changes nothing" do
    user = users(:two)
    user.provision(active: false)

    assert_no_changes -> { user.reload.attributes } do
      scim :put, scim_user_path(user), { userName: "TWO@example.com", active: false }
    end
    assert_response :ok
  end

  test "a PATCH without a path deactivates the user and ends their sessions, and another one brings them back" do
    user = users(:two)
    user.sessions.create!

    body = scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: false } })

    assert_response :ok
    assert_equal [ user.id.to_s, false ], body.values_at("id", "active")
    assert_predicate user.reload, :deactivated?
    assert_empty user.sessions

    scim :patch, scim_user_path(user), patch_op({ op: "replace", value: { active: true } })

    assert_response :ok
    assert_predicate user.reload, :active?
  end

  test "a DELETE ends the access of the user and their sessions, and they are gone for the identity provider alone" do
    user = users(:two)
    user.sessions.create!(signed_in_with: :sso)

    scim :delete, scim_user_path(user)

    assert_response :no_content
    assert_empty response.body
    assert_not_predicate user.reload, :active?
    assert_empty user.sessions
    assert_not_there user

    scim :post, scim_users_path, { userName: "two@example.com" }
    assert_response :created
    assert_predicate user.reload, :active?, "they left a group and came back"
    assert_equal [ projects(:main) ], user.projects
  end

  test "a PATCH can name the attribute in a path" do
    user = users(:two)

    scim :patch, scim_user_path(user), patch_op({ op: "Replace", path: "active", value: false }, { op: "replace", path: "userName", value: "One.Path@example.com" })

    assert_response :ok
    assert_predicate user.reload, :deactivated?
    assert_equal "one.path@example.com", user.email_address
  end

  test "a PATCH path can start with the schema of a User, in any case" do
    user = users(:two)

    scim :patch, scim_user_path(user), patch_op(
      { op: "replace", path: "#{USER_SCHEMA}:active", value: false },
      { op: "replace", path: "#{USER_SCHEMA.upcase}:USERNAME", value: "One.Schema@example.com" }
    )

    assert_response :ok
    assert_predicate user.reload, :deactivated?
    assert_equal "one.schema@example.com", user.email_address
  end

  test "a PATCH without a path changes the userName" do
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
    assert_not_predicate users(:two).reload, :deactivated?
  end

  {
    "no token" => {},
    "a wrong token" => { "Authorization" => "Bearer wrong" },
    "a token without Bearer" => { "Authorization" => TOKEN }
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
    def scim_headers
      { "Authorization" => "Bearer #{TOKEN}" }
    end

    def scim(method, path, body = nil, as: :scim)
      process method, path, params: body, headers: scim_headers, as: (as if body)
      response.parsed_body
    end

    def patch_op(*operations)
      { schemas: [ PATCH_SCHEMA ], Operations: operations }
    end

    def assert_not_there(user)
      assert_equal 0, scim(:get, scim_users_path(filter: %(userName eq "#{user.email_address}")))["totalResults"]
      whole = { userName: user.email_address, active: true }

      [ [ :get ], [ :put, whole ], [ :patch, patch_op({ op: "replace", value: whole }) ], [ :delete ] ].each do |verb, body|
        scim verb, scim_user_path(user), body
        assert_scim_error :not_found
      end
      assert_nil user.reload.active_at_provider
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

      assert_equal [ "two@example.com", true ], users(:two).reload.values_at(:email_address, :active_at_provider)
    end
end
