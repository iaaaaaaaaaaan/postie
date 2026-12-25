require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists every user with a status and actions" do
    get users_path

    assert_equal [
      [ "deactivated@example.com", "Deactivated", [ "Edit handles", "Reactivate" ] ],
      [ "no-password@example.com", "Active", [ "Edit handles", "Deactivate" ] ],
      [ "one@example.com", "Owner", [ "Edit handles" ] ],
      [ "two@example.com", "Active", [ "Edit handles", "Deactivate" ] ]
    ], listed_users
    assert_select ".list-item .badge svg", 4
    assert_select "a", "Add user"
  end

  test "index of an owner alone asks for the others in the middle, and still leads to the log" do
    User.where.not(id: users(:one)).destroy_all
    get users_path

    assert_select ".empty-state h2", "Only the owner is here"
    assert_equal [ [ "Changes", changes_path(at: "user") ], [ "Add user", new_user_path ] ], css_select("main a.button").map { [ it.text, it["href"] ] }
  end

  test "index shows a person by name, with the email address after it, and by the address alone without a name, names first" do
    users(:two).update!(full_name: "Grace Hopper")
    users(:no_password).update!(full_name: "no-password@example.com")

    get users_path

    assert_equal [
      [ "Grace Hopper", "two@example.com" ],
      [ "no-password@example.com", nil ],
      [ "deactivated@example.com", nil ],
      [ "one@example.com", nil ]
    ], css_select(".list-item").map { [ it.at_css(".list-title").text, it.at_css(".list-subtitle")&.text ] }
    assert_select "[aria-label='Deactivate no-password@example.com']"
  end

  test "each button names its person apart, also two people of one name and one named like the owner's address" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com")

    get users_path

    assert_equal [
      "Edit handles of Alex Kim (no-password@example.com)", "Deactivate Alex Kim (no-password@example.com)",
      "Edit handles of Alex Kim (two@example.com)", "Deactivate Alex Kim (two@example.com)",
      "Edit handles of one@example.com (deactivated@example.com)", "Reactivate one@example.com (deactivated@example.com)",
      "Edit handles of one@example.com"
    ], css_select(".list-actions [aria-label]").map { it["aria-label"] }
    assert_select "[aria-label='Edit handles of Alex Kim (two@example.com)'][href=?]", edit_user_handles_path(users(:two))
  end

  test "with SSO on, a user other than the owner adds and deactivates nobody, and sees no button for it" do
    sign_in_as users(:two)

    get users_path
    assert_equal [ [ "Edit handles" ] ], listed_users.map(&:last).uniq
    assert_select "a", text: "Add user", count: 0

    get new_user_path
    assert_redirected_to users_path
    assert_equal "Only the owner adds users while SSO is on.", flash[:alert]

    assert_no_difference -> { User.count } do
      post users_path, params: { user: { email_address: "new@example.com" } }
    end
    assert_redirected_to users_path
  end

  test "with SSO off, every user adds and deactivates users, but nobody deactivates the owner" do
    sign_in_as users(:two)

    without_sso { get users_path }

    assert_includes listed_users, [ "one@example.com", "Owner", [ "Edit handles" ] ]
    assert_includes listed_users, [ "no-password@example.com", "No password", [ "Edit handles", "Deactivate" ] ]
    assert_select "a", "Add user"
  end

  test "a user who signs in with SSO and has no password is active" do
    users(:no_password).update!(oidc_issuer: "https://idp.example.com", oidc_subject: "jun")

    get users_path

    assert_includes listed_users, [ "no-password@example.com", "Active", [ "Edit handles", "Deactivate" ] ]
  end

  { "OIDC_ISSUER changes" => [ "https://new-idp.example.com", "Cannot sign in" ], "SSO is off" => [ nil, "No password" ] }.each do |event, (issuer, status)|
    test "a user who signed in with SSO and has no password shows #{status} after #{event}" do
      original = Rails.configuration.x.oidc.issuer
      users(:no_password).update!(oidc_issuer: original, oidc_subject: "jun")
      Rails.configuration.x.oidc.issuer = issuer

      get users_path

      assert_includes listed_users, [ "no-password@example.com", status, [ "Edit handles", "Deactivate" ] ]
    ensure
      Rails.configuration.x.oidc.issuer = original
    end
  end

  test "a user that another issuer linked cannot sign in under SSO, also with a password from before" do
    users(:two).update!(oidc_issuer: "https://old-idp.example.com", oidc_subject: "grace")

    get users_path

    assert_includes listed_users, [ "two@example.com", "Cannot sign in", [ "Edit handles", "Deactivate" ] ]
  end

  test "new" do
    without_sso { get new_user_path }

    assert_select ".panel-narrow form .field-hint", "Postie mails a password link to this address."
    assert_select ".alert", false
  end

  test "new without mail names the way out" do
    without_sso { without_mail { get new_user_path } }

    assert_select ".alert", /Postie cannot send mail.*bin\/rails users:password_link/m
    assert_select ".panel-narrow form"
    assert_select ".field-hint", false
  end

  test "new with SSO on says that the user signs in with SSO, with mail or without" do
    [ -> { get new_user_path }, -> { without_mail { get new_user_path } } ].each do |visit|
      visit.call

      assert_select ".panel-narrow form .field-hint", "They sign in with SSO, with this address at your identity provider."
      assert_select ".alert", false
    end
  end

  test "with SSO on, create adds a user and mails no password link" do
    assert_no_emails { post users_path, params: { user: { email_address: "new@example.com" } } }

    assert_redirected_to users_path
    assert_nil User.find_by!(email_address: "new@example.com").password_digest
  end

  test "create adds a user and mails a password link to them" do
    mail = without_sso { capture_emails { post users_path, params: { user: { email_address: " New@Example.com " } } } }.sole

    user = User.find_by!(email_address: "new@example.com")
    assert_nil user.password_digest
    assert_equal [ "new@example.com" ], mail.to
    assert_redirected_to users_path
    assert_equal "Added new@example.com.", flash[:notice]
  end

  test "no screen shows the password link of another user" do
    get "/users/#{users(:two).id}/password_link"
    assert_response :not_found

    post users_path, params: { user: { email_address: "new@example.com" } }
    follow_redirect!
    assert_no_match "/passwords/", response.body
  end

  test "create sets only the email address" do
    post users_path, params: { user: { email_address: "new@example.com", password: "a new password", deactivated_at: Time.current } }

    user = User.find_by!(email_address: "new@example.com")
    assert_nil user.password_digest
    assert_nil user.deactivated_at
  end

  {
    "a taken" => [ "two@example.com", "Email address has already been taken" ],
    "an invalid" => [ "two", "Email address is invalid" ],
    "a blank" => [ "", "Email address is invalid" ]
  }.each do |problem, (email_address, error)|
    test "create with #{problem} email address" do
      assert_no_difference -> { User.count } do
        assert_no_emails { post users_path, params: { user: { email_address: } } }
      end

      assert_response :unprocessable_content
      assert_select "#user_email_address[aria-invalid=true]"
      assert_select "#user_email_address_error", error
    end
  end

  private
    def listed_users
      css_select(".list-item").map do |user|
        [ user.at_css(".list-title").text, user.at_css(".badge").text, user.css(".menu-item").map(&:text) ]
      end
    end
end
