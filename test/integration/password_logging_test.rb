require "test_helper"

class PasswordLoggingTest < ActionDispatch::IntegrationTest
  test "the log has no token of a password link" do
    token = users(:one).password_reset_token

    log = capture_log do
      get edit_password_path(token)
      assert_response :ok

      get "http://www.example.com//passwords/#{token}/edit"
      assert_response :ok

      patch password_path(token), params: { user: { password: "a new password", password_confirmation: "another password" } }
      assert_response :unprocessable_content

      get "/passwords/#{token}"
      assert_response :ok

      get "/passwords/#{token}/edit)"
      assert_redirected_to new_password_path

      patch password_path(token), params: { user: { password: "a new password", password_confirmation: "a new password" } }
      assert_redirected_to new_session_path(owner: true)

      get new_session_path
    end

    assert_match new_session_path, log
    assert_no_match token, log
  end

  test "the log has each fault of a password link, without its token" do
    token = users(:one).password_reset_token

    log = capture_log do
      with_forgery_protection do
        patch password_path(token), params: { user: { password: "a new password", password_confirmation: "a new password" } }, headers: { "Origin" => "https://other.example" }
        assert_response :unprocessable_content
      end
    end

    assert_match "ActionController::InvalidAuthenticityToken (HTTP Origin header (https://other.example) didn't match", log
    assert_no_match token, log
  end
end
