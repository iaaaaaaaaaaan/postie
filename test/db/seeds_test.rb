require "test_helper"

class SeedsTest < ActionDispatch::IntegrationTest
  setup { User.destroy_all }

  test "creates the owner, once, who signs in with the password while SSO is on" do
    assert_equal [ "Created the owner, admin@example.com.\n", "", true ], seed(email: "admin@example.com", password: "first password")
    assert_equal [ "", "", true ], seed(email: "other@example.com", password: "other password")
    assert_equal [ [ "admin@example.com", true ] ], User.pluck(:email_address, :owner)

    post session_path, params: { email_address: "admin@example.com", password: "first password" }
    assert_redirected_to root_path

    post session_path, params: { email_address: "other@example.com", password: "other password" }
    assert_redirected_to new_session_path
  end

  test "makes one project, with the owner as its admin, once" do
    forget_projects

    2.times { seed(email: "admin@example.com", password: "first password") }

    assert_equal [ "Main" ], Project.pluck(:name)
    assert_equal [ [ Project.first, User.first, true ] ], Membership.all.map { [ it.project, it.user, it.admin ] }
  end

  test "creates the owner in a postie whose users came first, as from SCIM" do
    User.create!(email_address: "ada@example.com")
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    assert_equal [ "Created the owner, admin@example.com.\n", "", true ], seed(email: "admin@example.com", password: "first password")

    post session_path, params: { email_address: "admin@example.com", password: "first password" }
    assert_redirected_to root_path
  end

  test "refuses the address of a user, who stays a person signed in with SSO" do
    person = User.create!(email_address: "ada@example.com", oidc_issuer: "https://idp.example.com", oidc_subject: "ada")

    assert_equal [ "", "Cannot create the owner. Email address has already been taken.\n", false ], seed(email: "Ada@example.com", password: "first password")

    assert_equal [ person ], User.all
    assert_equal [ false, nil, "ada" ], person.reload.values_at(:owner, :password_digest, :oidc_subject)
  end

  {
    "neither is set" => [ {}, "Set POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD." ],
    "both are empty" => [ { email: "", password: "" }, "Set POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD." ],
    "only the email address is set" => [ { email: "admin@example.com" }, "Set POSTIE_OWNER_PASSWORD." ],
    "only the password is set" => [ { password: "first password" }, "Set POSTIE_OWNER_EMAIL." ]
  }.each do |state, (variables, message)|
    test "without an owner, stops and names the variables to set when #{state}" do
      assert_equal [ "", "postie does not start without an owner. #{message}\n", false ], seed(**variables)
      assert_empty User.all
    end
  end

  {
    "a short password" => [ { password: "hunter2" }, "Password is too short (minimum is 12 characters)." ],
    "an address that is none" => [ { email: "admin" }, "Email address is invalid." ]
  }.each do |problem, (wrong, message)|
    test "fails on #{problem}, makes nothing, and does not print the password" do
      forget_projects
      variables = { email: "admin@example.com", password: "first password", **wrong }

      assert_equal [ "", "Cannot create the owner. #{message}\n", false ], seed(**variables)
      assert_empty User.all
      assert_empty Project.all
    end
  end

  [ %w[ sources token ], %w[ sources signing_secret ], %w[ destinations config ] ].each do |table, column|
    test "stops when it cannot read the #{column} of the #{table}, as with another key" do
      ApplicationRecord.connection.execute "UPDATE #{table} SET #{column} = 'from another key ' || id"

      output, error, success = seed(email: "admin@example.com", password: "first password")

      assert_not success
      assert_empty output
      assert_match "The ACTIVE_RECORD_ENCRYPTION_* keys are not those of this database.", error
      assert_empty User.all
    end
  end

  private
    # As in a new database. postie itself never deletes the last project.
    def forget_projects
      [ Source, Destination ].each(&:destroy_all)
      [ Membership, Change, Project ].each(&:delete_all)
    end

    # Returns what bin/rails db:seed prints to stdout and to stderr, and whether it succeeds.
    def seed(email: nil, password: nil)
      original = ENV.to_h
      ENV.update("POSTIE_OWNER_EMAIL" => email, "POSTIE_OWNER_PASSWORD" => password)
      success = true
      output = capture_io do
        Rails.application.load_seed
      rescue SystemExit => exit
        success = exit.success?
      end
      [ *output, success ]
    ensure
      ENV.replace(original)
    end
end
