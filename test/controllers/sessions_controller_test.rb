require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:one) }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "new in a Turbo Frame reloads the whole page" do
    get new_session_path, headers: { "Turbo-Frame" => "event_1" }

    assert_select "meta[name=turbo-visit-control][content=reload]"
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create sets a cookie that lasts as long as the session" do
    freeze_time
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_equal 7.days.from_now.httpdate, cookies.get_cookie("session_id").expires.httpdate
  end

  {
    "a wrong password" => [ :one, "wrong" ],
    "a blank password" => [ :one, "" ],
    "a deactivated user" => [ :deactivated, "password" ],
    "a user with no password" => [ :no_password, "password" ],
    "a user with no password and a blank password" => [ :no_password, "" ]
  }.each do |credentials, (user, password)|
    test "create with #{credentials}" do
      post session_path, params: { email_address: users(user).email_address, password: }

      assert_redirected_to new_session_path
      assert_nil cookies[:session_id]
      assert_equal "Try another email address or password.", flash[:alert]
    end
  end

  test "create with an unknown email address" do
    post session_path, params: { email_address: "missing@example.com", password: "password" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
    assert_equal "Try another email address or password.", flash[:alert]
  end

  test "create allows 10 attempts in 3 minutes" do
    10.times { post session_path, params: { email_address: "missing@example.com", password: "wrong" } }
    assert_equal "Try another email address or password.", flash[:alert]

    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
    assert_equal "Try again later.", flash[:alert]

    travel 3.minutes + 1.second
    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to root_path
  end

  test "destroy" do
    sign_in_as(@user)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
    assert_empty Session.all
  end
end
