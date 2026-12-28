require "test_helper"

class AuthenticationTest < ActionDispatch::IntegrationTest
  # What a person needs before they have a session, the webhooks, and what shows nothing of this postie.
  OPEN = [
    "GET /session/new", "POST /session", "GET /auth/oidc/initiate", "GET /auth/oidc/callback", "GET /auth/failure",
    "GET /passwords/new", "POST /passwords", "GET /passwords/1/edit", "PATCH /passwords/1", "PUT /passwords/1", "GET /passwords/1",
    "GET /hooks/1",
    "GET /up", "GET /ready",
    "GET /1",
    "GET /recede_historical_location", "GET /resume_historical_location", "GET /refresh_historical_location"
  ]

  test "every route needs a session, or the token of SCIM, but for the open ones" do
    requests = Rails.application.routes.routes.reject(&:internal).flat_map do |route|
      path = route.format(route.required_parts.index_with("1"))
      (route.verb.presence || "GET").split("|").map { "#{it} #{path}" }
    end

    answered = (requests - OPEN).reject do |request|
      verb, path = request.split
      public_send(verb.downcase, path)
      response.unauthorized? || response.location == new_session_url
    end
    assert_empty answered, "Anyone can open these"
    assert_empty OPEN - requests, "No route leads to these any more"
  end

  test "no browser keeps a copy of a page, and no page shows an old copy first, in which a person could write" do
    signed_out = [ new_session_path, new_password_path, edit_password_path(users(:one).password_reset_token) ]
    signed_in = [ wire_path, account_path, users_path, source_path(sources(:github)), edit_destination_path(destinations(:deploys)) ]

    { signed_out => -> { }, signed_in => -> { sign_in_as users(:one) } }.each do |pages, arrive|
      arrive.call
      pages.each do |page|
        get page
        assert_response :success
        assert_equal "no-store", response.headers["cache-control"], page
        assert_select "meta[name=turbo-cache-control][content=no-preview]", 1, page
      end
    end
  end

  test "a session lasts 7 days" do
    sign_in_as users(:one)

    travel 7.days - 1.minute
    get users_path
    assert_response :success

    travel 2.minutes
    get users_path
    assert_redirected_to new_session_path
  end

  test "a session of a user who loses access ends at once" do
    sign_in_as users(:two)
    get users_path
    assert_response :success

    Current.set(session: nil) { users(:two).deactivate }
    get users_path

    assert_redirected_to new_session_path
  end

  test "whoever leaves their last project is signed out, but for the owner" do
    payments = Project.create!(name: "Payments", users: users(:one, :two))
    people = users(:one, :two)
    people.each { |user| user.sessions.create! }
    payments.memberships.create!(user: users(:no_password), admin: true)
    projects(:main).memberships.create!(user: User.create!(email_address: "mina@example.com"), admin: true)

    people.each { |user| user.memberships.find_by!(project: projects(:main)).destroy! }
    assert_equal [ 1, 1 ], people.map { |user| user.sessions.count }

    people.each { |user| user.memberships.find_by!(project: payments).destroy! }
    assert_equal [ 1, 0 ], people.map { |user| user.sessions.count }
  end

  test "with SCIM on, a session waits until the identity provider tells of the person, but not that of the owner" do
    with_scim do
      { users(:one) => :success, users(:two) => :redirect }.each do |user, outcome|
        sign_in_as user
        get users_path
        assert_response outcome
      end

      users(:two).provision(active: true)
      get users_path
      assert_response :success
    end
  end

  test "reactivation does not bring back a session" do
    sign_in_as users(:two)
    Current.set(session: nil) do
      users(:two).deactivate
      users(:two).reactivate
    end

    get users_path

    assert_redirected_to new_session_path
  end

  test "a restored backup does not give the session of one user to another" do
    sign_in_as users(:one)

    Session.delete_all
    Session.connection.execute("DELETE FROM sqlite_sequence")
    users(:two).sessions.create!
    get users_path

    assert_redirected_to new_session_path
  end

  test "with SSO on, a password session ends, unless it is the owner's" do
    { users(:one) => :success, users(:two) => :redirect }.each do |user, outcome|
      cookies["session_id"] = signed_cookie(user.sessions.create!(signed_in_with: :password).id)
      get users_path
      assert_response outcome
    end

    without_sso { get users_path }
    assert_response :success

    cookies["session_id"] = signed_cookie(users(:two).sessions.create!(signed_in_with: :sso).id)
    get users_path
    assert_response :success
  end

  test "sign-in leads back to the screen that asked for it, and not to what a page asks for by itself" do
    get new_user_path
    get event_body_path(events(:push)), as: :json
    sign_in

    assert_redirected_to new_user_path
  end

  test "sign-in after an action that needed a session leads to the first screen" do
    delete session_path
    sign_in

    assert_redirected_to root_path
  end

  private
    def sign_in
      post session_path, params: { email_address: users(:one).email_address, password: "password" }
    end

    def signed_cookie(value)
      ActionDispatch::TestRequest.create.cookie_jar.tap { it.signed[:session_id] = value }[:session_id]
    end
end
