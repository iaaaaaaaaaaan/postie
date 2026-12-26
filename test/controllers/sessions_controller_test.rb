require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:one) }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "new leads a signed-in user to the wire, with what the page before said" do
    sign_in_as @user
    get edit_password_path(users(:two).password_reset_token)
    assert_redirected_to new_session_path

    follow_redirect!
    assert_redirected_to root_path
    follow_redirect!
    assert_select "[role=status]", /You sign in with SSO now, so this password link works no more\./
  end

  test "new shows the form to a user whose session ended" do
    sign_in_as @user
    travel Session::LIFETIME + 1.minute

    get new_session_path

    assert_select "form[action=?]", session_path
  end

  test "new in a Turbo Frame reloads the whole page" do
    get new_session_path, headers: { "Turbo-Frame" => "event_1" }

    assert_select "meta[name=turbo-visit-control][content=reload]"
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_redirected_to root_path
    assert cookies[:session_id]
    assert_equal [ "password" ], @user.sessions.pluck(:signed_in_with)
  end

  test "the log has neither the password nor the address of a sign-in" do
    log = capture_log { post session_path, params: { email_address: "one@example.com", password: "a private password" } }

    assert_match "SessionsController#create", log
    assert_no_match(/a private password|one@example/, log)
  end

  test "each sign-in of the owner mails the address of the owner" do
    mail = capture_emails do
      post session_path, params: { email_address: @user.email_address, password: "password" }, headers: { "User-Agent" => "Firefox/150.0", "REMOTE_ADDR" => "203.0.113.7" }
    end.sole

    assert_equal [ "one@example.com" ], mail.to
    assert_equal "Someone signed in to Postie as the owner", mail.subject
    [ mail.text_part, mail.html_part ].each do |part|
      assert_match(/from 203\.0\.113\.7, with Firefox\/150\.0\./, part.decoded)
      assert_includes part.decoded, "http://example.com/passwords/new"
    end
  end

  test "a sign-in of anyone else mails nobody" do
    without_sso do
      assert_no_emails { post session_path, params: { email_address: users(:two).email_address, password: "password" } }
    end
    assert_redirected_to root_path
  end

  test "with SSO on, create refuses the right password of anyone but the owner, as it refuses a wrong one or an unknown address" do
    answers = { "two@example.com" => "password", "one@example.com" => "wrong", "missing@example.com" => "password" }.map do |email_address, password|
      post session_path, params: { email_address:, password: }
      [ response.location, flash[:alert] ]
    end

    assert_equal [ [ new_session_url, "Try another email address or password." ] ] * 3, answers
    assert_nil cookies[:session_id]
    assert_empty users(:two).sessions
  end

  test "with SSO off, create signs in anyone with the right password" do
    without_sso { post session_path, params: { email_address: users(:two).email_address, password: "password" } }

    assert_redirected_to root_path
    assert_equal [ "password" ], users(:two).sessions.pluck(:signed_in_with)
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
