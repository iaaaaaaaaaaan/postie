require "application_system_test_case"
require "test_helpers/design_audit"

class SignInTest < ApplicationSystemTestCase
  include DesignAudit

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the signed-out screens #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      visit new_session_path
      assert_emulated(scheme:, width:, touch:)
      assert_button "Sign in with SSO"
      assert_design "sign-in #{label}", lacking: [ "scroll regions" ]

      fill_in "Email address", with: "one@example.com"
      fill_in "Password", with: "wrong"
      click_on "Sign in"
      assert_text "Try another email address or password."
      assert_design "sign-in #{label}, with an alert", lacking: [ "scroll regions" ]

      click_on "Forgot password?"
      assert_selector "h1", text: "Forgot password?"
      assert_design "forgot password #{label}", lacking: [ "scroll regions" ]

      visit edit_password_path("expired")
      assert_text "Password link is invalid or has expired."
      assert_design "forgot password #{label}, with an alert", lacking: [ "scroll regions" ]

      without_mail do
        visit new_password_path
        assert_text "Postie cannot send mail."
        assert_design "forgot password #{label}, without mail", lacking: [ "controls", "scroll regions" ]
      end

      visit edit_password_path(users(:one).password_reset_token)
      assert_selector "h1", text: "Set password"
      assert_design "set password #{label}", lacking: [ "scroll regions" ]

      fill_in "Password", with: "short"
      fill_in "Password confirmation", with: "different"
      click_on "Set password"
      assert_selector ".field-error", count: 2
      assert_design "set password #{label}, with errors", lacking: [ "scroll regions" ]
    end

    test "the signed-in screens #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      visit users_path
      assert_emulated(scheme:, width:, touch:)
      assert_design "users #{label}", lacking: [ "controls", "scroll regions" ]

      visit account_path
      assert_text "This is the owner account."
      assert_design "account #{label}", lacking: [ "controls", "scroll regions" ]
      visit users_path

      click_on "Deactivate", match: :first
      assert_text "Deactivated no-password@example.com."
      assert_design "users #{label}, with a notice", lacking: [ "controls", "scroll regions" ]

      click_on "Add user"
      assert_selector "h1", text: "Add user"
      assert_design "add user #{label}", lacking: [ "scroll regions" ]

      fill_in "Email address", with: "two@example.com"
      click_on "Add user"
      assert_selector ".field-error", count: 1
      assert_design "add user #{label}, with an error", lacking: [ "scroll regions" ]

      without_sso do
        without_mail do
          visit new_user_path
          assert_text "Postie cannot send mail."
          assert_design "add user #{label}, without mail", lacking: [ "scroll regions" ]
        end
      end

      fill_in "Email address", with: "#{"new" * 20}@example.com"
      click_on "Add user"
      assert_text "Added #{"new" * 20}@example.com."
      assert_design "users #{label}, with a long email address", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "without SSO, a new user sets a password and signs in" do
    without_sso do
      sign_in_as users(:one)
      click_on "Users"
      click_on "Add user"
      fill_in "Email address", with: "new@example.com"
      mail = capture_emails do
        click_on "Add user"
        assert_text "Added new@example.com."
      end.sole

      using_session "new user" do
        visit URI(mail.text_part.decoded[/http\S+/]).request_uri
        fill_in "Password", with: "a new password"
        fill_in "Password confirmation", with: "a new password"
        click_on "Set password"
        assert_text "Password has been set."

        sign_in_as User.find_by!(email_address: "new@example.com"), password: "a new password"
        assert_selector ".shell-foot", text: "new@example.com"
      end
    end
  end

  test "with SSO on, a person signs in with SSO, and the owner alone with a password" do
    OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(provider: "oidc", uid: "two", info: { email: "two@example.com", email_verified: true })

    visit new_session_path
    click_on "Sign in with SSO"
    assert_selector ".shell-foot", text: "two@example.com"
    visit account_path
    assert_text "You sign in with SSO."
    within("main") { click_on "Sign out" }

    fill_in "Email address", with: "two@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in"
    assert_text "Try another email address or password."
    assert_button "Sign in with SSO"

    mail = capture_emails do
      fill_in "Email address", with: "one@example.com"
      fill_in "Password", with: "password"
      click_on "Sign in"
      assert_selector ".shell-foot", text: "one@example.com"
    end.sole
    assert_equal [ "one@example.com" ], mail.to
  ensure
    OmniAuth.config.mock_auth[:oidc] = nil
  end

  test "the address for the dashboard of the identity provider signs a person in with no click" do
    OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(provider: "oidc", uid: "two", info: { email: "two@example.com", email_verified: true })

    visit "/auth/oidc/initiate?iss=https://idp.example.com"

    assert_selector ".shell-foot", text: "two@example.com"
    assert_current_path root_path
  ensure
    OmniAuth.config.mock_auth[:oidc] = nil
  end

  test "Back and a reload after a sign-in with a password keep a person on the first screen" do
    [ Event, Source ].each(&:delete_all)
    sign_in_as users(:one)
    click_on "Stripe"
    assert_selector "h1", text: "Send a webhook here"

    page.go_back
    assert_signed_in_on_the_wire
    page.refresh
    assert_signed_in_on_the_wire
  end

  test "without JavaScript, Back after a sign-in with a password leads to the wire" do
    emulate(scheme: "light", width: 1440, touch: false, javascript: false)
    sign_in_as users(:one)

    page.go_back

    assert_signed_in_on_the_wire
  end

  test "Back after a sign-in with SSO leads to the wire, also where the person signed out before" do
    OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(provider: "oidc", uid: "two", info: { email: "two@example.com", email_verified: true })

    visit new_session_path
    2.times do
      click_on "Sign in with SSO"
      assert_signed_in_on_the_wire
      page.go_back
      assert_signed_in_on_the_wire
      click_on "Sign out"
      assert_button "Sign in with SSO"
    end
  ensure
    OmniAuth.config.mock_auth[:oidc] = nil
  end

  [ true, false ].each do |javascript|
    test "Back after Sign out shows no page of the person who signed out, #{javascript ? "with" : "without"} JavaScript" do
      emulate(scheme: "light", width: 1440, touch: false, javascript:)
      sign_in_as users(:one)
      [ users_path, sources_path, account_path ].each { visit it }
      within("main") { click_on "Sign out" }
      assert_button "Sign in with SSO"

      3.times do
        page.go_back
        assert_button "Sign in with SSO"
        assert_no_selector ".shell"
      end
    end
  end

  test "Back after Sign out shows no page of a person who came by a password link" do
    visit edit_password_path(users(:one).password_reset_token)
    fill_in "Password", with: "a-long-password", exact: true
    fill_in "Password confirmation", with: "a-long-password"
    click_on "Set password"
    assert_text "Password has been set."
    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "a-long-password"
    click_on "Sign in"
    click_on "Destinations"
    assert_selector "h1", text: "Destinations"
    visit account_path
    within("main") { click_on "Sign out" }
    assert_button "Sign in with SSO"

    3.times do
      page.go_back
      assert_no_selector ".shell"
    end
  end

  # While Figtree loads, Safari would hide a password behind a dot that Figtree lacks.
  test "a password never waits for its font in that of the system" do
    visit new_session_path

    assert_no_match "system-ui", find_field("Password").style("font-family")["font-family"]
  end

  test "a phone signs out from the page of the account" do
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)
    assert_no_button "Sign out"

    click_on "Account"
    assert_selector "main", text: "one@example.com"
    click_on "Sign out"

    assert_button "Sign in"
  end

  private
    def assert_signed_in_on_the_wire
      assert_selector ".shell-place[aria-current=page]", text: /wire/i
      assert_no_button "Sign in"
      assert_current_path root_path
    end
end
