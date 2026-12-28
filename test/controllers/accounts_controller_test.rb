require "test_helper"

class AccountsControllerTest < ActionDispatch::IntegrationTest
  test "the account of the owner says that it is the owner, which signs in with its password and never with SSO" do
    sign_in_as users(:one)

    get account_path

    assert_select "main", /one@example\.com\s+Owner\s+The owner signs in with a password and never with SSO\. Each sign-in sends a mail to this address\./
    assert_select "main form[action='#{session_path}'] button", text: "Sign out"
  end

  test "the account of a new owner without a password says how to set one, and one without mail promises none" do
    sign_in_as users(:one)
    without_mail { get account_path }
    assert_select "main", /never with SSO\.\s+Sign out/

    users(:one).update!(password: nil)
    get account_path
    assert_select "main", /You have none yet\. To set one, ask for a link with “Forgot password\?” on the sign-in page\./
  end

  {
    "SSO on" => [ true, {}, "You sign in with SSO." ],
    "SSO off and a password" => [ false, {}, "You sign in with your password." ],
    "SSO off and no password" => [ false, { password_digest: nil }, "You have no password. To sign in again, ask for a link with “Forgot password?”." ],
    "SSO on and a link by another issuer" => [ true, { oidc_issuer: "https://old-idp.example.com", oidc_subject: "grace" }, "The SSO issuer that linked you is not the one postie uses now, so you cannot sign in again." ]
  }.each do |ways, (sso, attributes, words)|
    test "the account of a person with #{ways}" do
      sign_in_as users(:two)
      users(:two).update_columns(attributes) if attributes.any?

      sso ? get(account_path) : without_sso { get account_path }

      assert_select "main", /two@example\.com\s+#{Regexp.escape(words)}/
    end
  end

  test "the account of a person with a name shows it above the email address, here and in the navigation" do
    sign_in_as users(:two)
    users(:two).update!(full_name: "Grace Hopper")

    get account_path

    assert_select "main", /Grace Hopper\s+two@example\.com\s+You sign in with SSO\./
    assert_select ".shell-foot .shell-place-live", "Grace Hopper"
  end
end
