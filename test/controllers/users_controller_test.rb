require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists every user with a status and actions" do
    get users_path

    assert_equal [
      [ "deactivated@example.com", "Deactivated", [ "Remove", "Reactivate" ] ],
      [ "no-password@example.com", nil, [ "Make admin", "Remove", "Make owner", "Deactivate" ] ],
      [ "one@example.com", "Owner", [] ],
      [ "two@example.com", nil, [ "Make admin", "Remove", "Make owner", "Deactivate" ] ]
    ], listed_users
    assert_select ".list-item .badge svg", 2
    assert_select ".list-item .menu", 3
    assert_select "a", "Add user"
  end

  test "index of an owner alone asks for the others in the middle, and still leads to the log" do
    User.where.not(id: users(:one)).destroy_all
    get users_path

    assert_select ".empty-state h2", "Only the owner is here"
    assert_equal [ [ "Changes", owner_changes_path ], [ "Add user", new_user_path ] ], css_select("main a.button").map { [ it.text, it["href"] ] }
  end

  test "index has the users of the project, and what somebody may do to each of them" do
    payments = Project.create!(name: "Payments", users: [ users(:one), users(:two), users(:no_password) ])
    make_admin users(:two), of: payments

    without_sso do
      get users_path(payments)
      assert_equal [
        [ "no-password@example.com", "No password", [ "Make admin", "Remove from Payments" ] ],
        [ "one@example.com", "Owner", [] ],
        [ "two@example.com", "Admin", [ "Remove as admin", "Remove from Payments" ] ]
      ], listed_users

      sign_in_as users(:two)
      get users_path(payments)
      assert_equal [ [ "Make admin", "Remove from Payments" ], [], [] ], listed_users.map(&:last)
      assert_select "main .note", false
    end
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
      "Make admin: Alex Kim (no-password@example.com)",
      "Remove: Alex Kim (no-password@example.com)",
      "Make owner: Alex Kim (no-password@example.com)",
      "Deactivate Alex Kim (no-password@example.com)",
      "Make admin: Alex Kim (two@example.com)",
      "Remove: Alex Kim (two@example.com)",
      "Make owner: Alex Kim (two@example.com)",
      "Deactivate Alex Kim (two@example.com)",
      "Remove: one@example.com (deactivated@example.com)",
      "Reactivate one@example.com (deactivated@example.com)"
    ], css_select(".list-actions .menu [aria-label]").map { it["aria-label"] }
    assert_select "form[action=?] [aria-label='Deactivate Alex Kim (two@example.com)']", owner_user_deactivation_path(users(:two))
  end

  test "somebody who is no admin sees no button, and postie refuses each press" do
    sign_in_as users(:two)

    get users_path
    assert_equal [ [] ], listed_users.map(&:last).uniq
    assert_select "a", text: "Add user", count: 0
    assert_select "main .note", "Only the owner adds and removes users."

    Project.create!(name: "Payments")
    get users_path
    assert_select "main .note", "Only an admin adds and removes users."

    make_admin users(:no_password)
    presses = [
      -> { get new_user_path },
      -> { post users_path, params: { user: { email_address: "new@example.com" } } },
      -> { delete user_path(users(:deactivated)) },
      -> { post user_admin_path(users(:two)) },
      -> { delete user_admin_path(users(:no_password)) }
    ]
    assert_no_changes -> { [ User.count, Membership.order(:id).pluck(:user_id, :admin) ] } do
      presses.each do |press|
        press.call
        assert_redirected_to users_path
        assert_equal "Only an admin adds and removes users.", flash[:alert]
      end
    end
  end

  test "an admin adds and removes users, but nobody the owner or themselves" do
    make_admin users(:two)
    sign_in_as users(:two)

    without_sso do
      assert_difference -> { projects(:main).users.count } do
        post users_path, params: { user: { email_address: "new@example.com" } }
      end
      get users_path
      assert_includes listed_users, [ "one@example.com", "Owner", [] ]
      assert_includes listed_users, [ "no-password@example.com", "No password", [ "Make admin", "Remove" ] ]
      assert_select "a", "Add user"

      delete user_path(users(:no_password))
      assert_redirected_to users_path
      assert_equal "Removed no-password@example.com.", flash[:notice]
      assert_not_includes projects(:main).users, users(:no_password)

      assert_no_difference -> { Membership.count } do
        [ users(:one), users(:two) ].each do |user|
          delete user_path(user)
          assert_response :not_found
        end
      end
    end
  end

  test "somebody who is in postie comes into another project without a mail, and leaves only this one" do
    payments = Project.create!(name: "Payments", users: [ users(:one) ])

    without_sso do
      get new_user_path(payments)
      assert_select ".field-hint",
        "They are added to Payments only. Somebody who is new to postie gets a password link by mail."

      assert_no_emails { post users_path(payments), params: { user: { email_address: "Two@example.com" } } }
    end
    assert_equal "Added two@example.com.", flash[:notice]
    assert_equal [ payments, projects(:main) ], users(:two).projects.order(id: :desc)
    assert_equal "one@example.com added the user two@example.com", payments.change_log.last.sentence

    delete user_path(users(:two), project_id: payments)
    assert_equal "Removed two@example.com from Payments.", flash[:notice]
    assert_equal [ projects(:main) ], users(:two).projects.reload
    assert_equal "one@example.com removed the user two@example.com", payments.change_log.last.sentence
  end

  test "every admin sees who waits, and adds them" do
    luis = User.create!(email_address: "luis@example.com", full_name: "Luis Ortega", oidc_subject: "luis")
    luis.sessions.create!(signed_in_with: :sso, created_at: 12.minutes.ago)
    User.create!(email_address: "emma@example.com") # Only the identity provider knows her yet.
    payments = Project.create!(name: "Payments", users: [ users(:one) ])

    get users_path(payments)
    assert_select ".panel", /\A\s*Waiting for access\s+They are in no project yet\. Add only those who belong to Payments\./
    assert_equal [ [ "Luis Ortega", nil, [] ] ], listed_users.first(1)
    assert_select ".list-subtitle", "luis@example.com · signed in 12 min ago"
    assert_select "a[aria-current=page] .shell-place-live", "1 waiting"
    assert_no_match "emma@example.com", response.body

    sign_in_as users(:two)
    get users_path
    assert_no_match(/luis|waiting/i, response.body)

    make_admin users(:two)
    get users_path
    form = css_select("form").find { |one| one.text.strip == "Add" }
    post form["action"], params: { user: { email_address: form.at_css("[name='user[email_address]']")["value"] } }
    assert_equal [ projects(:main) ], luis.projects
    get users_path
    assert_no_match(/waiting/i, response.body)
  end

  test "with one project, the owner deactivates somebody who waits, and an admin does not" do
    luis = User.create!(email_address: "luis@example.com")
    luis.sessions.create!(signed_in_with: :sso)
    make_admin users(:two)

    sign_in_as users(:two)
    get users_path
    assert_equal [ "luis@example.com", nil, [] ], listed_users.first

    sign_in_as users(:one)
    get users_path
    assert_equal [ "luis@example.com", nil, [ "Deactivate" ] ], listed_users.first
    post css_select(".list-item form").find { |one| one.text.strip == "Deactivate" }["action"]
    assert_empty User.waiting
  end

  test "with SCIM on, the owner reads what the identity provider did, and reactivates only whom they deactivated" do
    with_scim do
      users(:two).provision(active: false)

      get users_path

      assert_equal [
        [ "deactivated@example.com", "Deactivated", [ "Remove", "Reactivate" ] ],
        [ "no-password@example.com", "Cannot sign in", [ "Make admin", "Remove", "Deactivate" ] ],
        [ "one@example.com", "Owner", [] ],
        [ "two@example.com", "Deactivated", [ "Remove" ] ]
      ], listed_users
      assert_equal [
        "They can sign in once your identity provider tells postie of them.",
        "Your identity provider deactivated them, and only it can reactivate them."
      ], css_select(".list-body").map(&:text)
    end

    get users_path
    assert_equal [ "two@example.com", nil, [ "Make admin", "Remove", "Make owner", "Deactivate" ] ], listed_users.last,
      "without SCIM"
  end

  test "a user that another issuer linked cannot sign in under SSO, also with a password from before" do
    users(:two).update!(oidc_issuer: "https://old-idp.example.com", oidc_subject: "grace")

    get users_path

    assert_includes listed_users, [ "two@example.com", "Cannot sign in", [ "Make admin", "Remove", "Make owner", "Deactivate" ] ]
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
    user = User.find_by!(email_address: "new@example.com")
    assert_nil user.password_digest
    assert_equal [ projects(:main) ], user.projects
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
    without_sso do
      post users_path, params: { user: { email_address: "new@example.com" } }
      follow_redirect!
    end

    assert_select ".list-item", /new@example\.com/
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
    def make_admin(user, of: projects(:main))
      of.memberships.find_by!(user:).update!(admin: true)
    end

    def listed_users
      css_select(".list-item").map do |user|
        [ user.at_css(".list-title").text, user.at_css(".badge")&.text, user.css(".menu-item").map(&:text) ]
      end
    end
end
