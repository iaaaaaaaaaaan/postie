require "test_helper"

class AccountsControllerTest < ActionDispatch::IntegrationTest
  ISSUER = Rails.configuration.x.oidc.issuer

  {
    "a password" => [ {}, "You sign in with your password." ],
    "SSO" => [ { password_digest: nil, oidc_issuer: ISSUER, oidc_subject: "1" }, "You sign in with SSO." ],
    "SSO and a password" => [ { oidc_issuer: ISSUER, oidc_subject: "1" }, "You sign in with SSO, or with your password." ],
    "only the SSO of before" => [ { password_digest: nil, oidc_issuer: "https://old.example.com", oidc_subject: "1" }, "You have no password. To sign in again, ask for a link with “Forgot password?”." ],
    "a password and the SSO of before" => [ { oidc_issuer: "https://old.example.com", oidc_subject: "1" }, "You sign in with your password." ]
  }.each do |ways, (attributes, words)|
    test "the account of a person with #{ways}" do
      sign_in_as users(:one)
      users(:one).update_columns(oidc_issuer: nil, **attributes)

      get account_path

      assert_select "main", /one@example\.com\s+#{Regexp.escape(words)}/
      assert_select "main form[action='#{session_path}'] button", text: "Sign out"
    end
  end
end
