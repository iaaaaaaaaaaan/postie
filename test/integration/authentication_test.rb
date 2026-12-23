require "test_helper"

class AuthenticationTest < ActionDispatch::IntegrationTest
  {
    "/" => %i[ get ],
    "/account" => %i[ get ],
    "/events" => %i[ get ],
    "/events/1" => %i[ get ],
    "/events/1/body" => %i[ get ],
    "/connections" => %i[ get post ],
    "/connections/new" => %i[ get ],
    "/connections/1" => %i[ patch put delete ],
    "/connections/1/edit" => %i[ get ],
    "/destinations" => %i[ get post ],
    "/destinations/new" => %i[ get ],
    "/destinations/1" => %i[ patch put delete ],
    "/destinations/1/edit" => %i[ get ],
    "/sources" => %i[ get post ],
    "/sources/new" => %i[ get ],
    "/sources/1" => %i[ get patch put delete ],
    "/sources/1/edit" => %i[ get ],
    "/sources/1/kind" => %i[ patch put ],
    "/sources/1/token" => %i[ patch put ],
    "/users" => %i[ get post ],
    "/users/new" => %i[ get ],
    "/users/1/deactivation" => %i[ post delete ],
    "/session" => %i[ delete ]
  }.each do |path, verbs|
    verbs.each do |verb|
      test "#{verb.upcase} #{path} needs a session" do
        public_send(verb, path)
        assert_redirected_to new_session_path
      end
    end
  end

  test "the health check needs no session" do
    get rails_health_check_path
    assert_response :success
  end

  test "no browser keeps a copy of a page" do
    signed_out = [ new_session_path, new_password_path, edit_password_path(users(:one).password_reset_token) ]
    signed_in = [ root_path, account_path, users_path, source_path(sources(:github)), edit_destination_path(destinations(:deploys)) ]

    { signed_out => -> { }, signed_in => -> { sign_in_as users(:one) } }.each do |pages, arrive|
      arrive.call
      pages.each do |page|
        get page
        assert_response :success
        assert_equal "no-store", response.headers["cache-control"], page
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

    users(:two).update!(deactivated_at: Time.current)
    get users_path

    assert_redirected_to new_session_path
  end

  test "reactivation does not bring back a session" do
    sign_in_as users(:two)
    users(:two).deactivate
    users(:two).reactivate

    get users_path

    assert_redirected_to new_session_path
  end

  test "a restored backup does not give the session of one user to another" do
    Session.connection.reset_pk_sequence!(:sessions)
    sign_in_as users(:one)

    Session.delete_all
    Session.connection.reset_pk_sequence!(:sessions)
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

  test "sign-in leads back to the screen that asked for it" do
    get new_user_path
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
