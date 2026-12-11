require "test_helper"

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:no_password) }

  test "new" do
    get new_password_path

    assert_select "form"
    assert_select ".alert", false
  end

  test "new without mail names the way out instead of the form" do
    without_mail { get new_password_path }

    assert_select ".alert", /Postie cannot send mail.*bin\/rails users:password_link/m
    assert_select "form", false
  end

  {
    "a user" => [ "one@example.com", :one ],
    "a user with no password" => [ "no-password@example.com", :no_password ],
    "a user in another case" => [ " ONE@Example.com ", :one ],
    "a deactivated user" => [ "deactivated@example.com", nil ],
    "nobody" => [ "missing@example.com", nil ]
  }.each do |owner, (email_address, user)|
    test "create with the email address of #{owner}" do
      post passwords_path, params: { email_address: }

      assert_redirected_to new_session_path
      assert_equal "Password link sent (if a user with that email address exists).", flash[:notice]
      assert_enqueued_jobs 1
      assert_enqueued_email_with PasswordsMailer, :reset, args: [ user && users(user) ]
    end
  end

  test "create without an email address" do
    [ {}, { email_address: "" }, { email_address: [ "one@example.com" ] } ].each do |params|
      post passwords_path, params: params
      assert_response :bad_request
    end
  end

  test "create allows 10 requests in 3 minutes" do
    10.times { |number| ask_for_link "user-#{number}@example.com" }
    assert_enqueued_emails 10

    ask_for_link "one@example.com"
    assert_refused
    assert_enqueued_emails 10

    travel 3.minutes + 1.second
    ask_for_link "one@example.com"
    assert_enqueued_emails 11
  end

  %w[ one missing ].each do |name|
    test "create allows 3 requests in 15 minutes for #{name}@example.com, from any IP address" do
      [ "#{name}@example.com", "#{name.upcase}@example.com", " #{name}@example.com" ].each_with_index do |email_address, number|
        ask_for_link email_address, from: "203.0.113.#{number}"
      end
      assert_enqueued_emails 3

      ask_for_link "#{name}@Example.com", from: "203.0.113.4"
      assert_refused
      assert_enqueued_emails 3

      ask_for_link "two@example.com", from: "203.0.113.4"
      assert_enqueued_emails 4

      travel 15.minutes + 1.second
      ask_for_link "#{name}@example.com", from: "203.0.113.4"
      assert_enqueued_emails 5
    end
  end

  test "edit" do
    get edit_password_path(@user.password_reset_token)
    assert_response :success
  end

  test "edit with invalid password reset token" do
    assert_link_rejected "invalid token"
  end

  test "update" do
    @user.sessions.create!

    set_password @user.password_reset_token, "a new password"

    assert_redirected_to new_session_path
    assert_equal "Password has been set.", flash[:notice]
    assert_empty Session.all
    assert_sign_in "a new password"
  end

  test "update replaces an old password" do
    @user = users(:one)

    set_password @user.password_reset_token, "a new password"

    assert_no_sign_in "password"
    assert_sign_in "a new password"
  end

  test "a link works once" do
    token = @user.password_reset_token
    set_password token, "a new password"

    assert_link_rejected token
    assert_sign_in "a new password"
  end

  test "a link works for 24 hours" do
    token = @user.password_reset_token

    travel 24.hours - 1.second
    get edit_password_path(token)
    assert_response :success

    travel 2.seconds
    assert_link_rejected token
  end

  test "a link of a deactivated user does not work" do
    token = @user.password_reset_token
    @user.deactivate

    assert_link_rejected token
  end

  test "reactivation does not bring back a link" do
    token = @user.password_reset_token
    @user.deactivate
    @user.reactivate

    assert_link_rejected token
  end

  {
    "blank" => [ "", "", :password, "Password can't be blank" ],
    "missing" => [ nil, nil, :password, "Password can't be blank" ],
    "short" => [ "a" * 11, "a" * 11, :password, "Password is too short (minimum is 12 characters)" ],
    "over 72 bytes" => [ "é" * 37, "é" * 37, :password, "Password is too long" ],
    "mismatched" => [ "a new password", "another password", :password_confirmation, "Password confirmation doesn't match Password" ]
  }.each do |problem, (password, confirmation, field, error)|
    test "update with a #{problem} password" do
      assert_no_changes -> { @user.reload.password_digest } do
        set_password @user.password_reset_token, password, confirmation
      end

      assert_response :unprocessable_content
      assert_select "#user_#{field}[aria-invalid=true][aria-describedby~=user_#{field}_error]"
      assert_select "#user_#{field}_error", error
      assert_select ".field-error", 1
    end
  end

  private
    def ask_for_link(email_address, from: "127.0.0.1")
      self.remote_addr = from
      post passwords_path, params: { email_address: }
    end

    def assert_refused
      assert_redirected_to new_password_path
      assert_equal "Try again later.", flash[:alert]
    end

    def set_password(token, password, confirmation = password)
      put password_path(token), params: { user: { password:, password_confirmation: confirmation } }
    end

    def assert_link_rejected(token)
      assert_no_changes -> { @user.reload.password_digest } do
        get edit_password_path(token)
        assert_rejected

        set_password token, "a stolen password"
        assert_rejected
      end
    end

    def assert_rejected
      assert_redirected_to new_password_path
      assert_equal "Password link is invalid or has expired. Ask for a new one.", flash[:alert]
    end

    def assert_sign_in(password)
      post session_path, params: { email_address: @user.email_address, password: }
      assert_redirected_to root_path
    end

    def assert_no_sign_in(password)
      post session_path, params: { email_address: @user.email_address, password: }
      assert_redirected_to new_session_path
    end
end

class PasswordsControllerConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  test "a link works once, even for two requests at the same moment" do
    user = users(:one)
    token = user.password_reset_token
    passwords = [ "first password", "second password" ]
    requests = []

    user.with_lock do
      requests = passwords.map do |password|
        browser = open_session
        Thread.new do
          browser.put password_path(token), params: { user: { password:, password_confirmation: password } }
          browser.response.location
        end
      end
      wait_until_blocked requests
    end
    locations = requests.map(&:value)

    assert_equal [ new_password_url, new_session_url ], locations.sort
    assert user.reload.authenticate(passwords[locations.index(new_session_url)])
  end

  private
    def wait_until_blocked(requests)
      Timeout.timeout(5) do
        until User.uncached { User.lease_connection.select_value("SELECT count(*) FROM pg_locks WHERE NOT granted") } >= requests.size
          sleep 0.01
        end
      end
    end
end
