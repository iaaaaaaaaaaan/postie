require "test_helper"

class SeedsTest < ActionDispatch::IntegrationTest
  NO_OWNER = "No owner exists. Set POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD, and run bin/rails db:seed to create the owner."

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

  test "makes one project, with the owner as its admin, also when the owner comes later" do
    [ Source, Destination, Membership, Project ].each(&:destroy_all)

    seed
    seed(email: "admin@example.com", password: "first password")
    seed

    assert_equal [ "Main" ], Project.pluck(:name)
    assert_equal [ [ Project.first, User.first, true ] ], Membership.all.map { [ it.project, it.user, it.admin ] }
  end

  test "creates the owner in a postie whose users came first, as from SCIM" do
    User.create!(email_address: "ada@example.com")
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    assert_equal [ "#{NO_OWNER}\n", "", true ], seed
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

  test "creates no user, and tells the operator which variables to set, when neither is set" do
    [ {}, { email: "", password: "" } ].each do |variables|
      assert_equal [ "#{NO_OWNER}\n", "", true ], seed(**variables)
    end

    assert_empty User.all
  end

  {
    "only the email address" => [ { email: "admin@example.com" }, "Set both POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD." ],
    "only the password" => [ { password: "first password" }, "Set both POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD." ],
    "a short password" => [ { email: "admin@example.com", password: "hunter2" }, "Password is too short (minimum is 12 characters)." ]
  }.each do |problem, (variables, message)|
    test "fails on #{problem} and does not print the password" do
      assert_equal [ "", "Cannot create the owner. #{message}\n", false ], seed(**variables)
      assert_empty User.all
    end
  end

  private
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
