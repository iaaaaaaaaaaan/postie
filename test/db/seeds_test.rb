require "test_helper"

class SeedsTest < ActionDispatch::IntegrationTest
  setup { User.destroy_all }

  test "creates the first user, once" do
    assert_equal [ "Created the first user, admin@example.com.\n", "", true ], seed(email: "admin@example.com", password: "first password")
    assert_equal [ "", "", true ], seed(email: "other@example.com", password: "other password")

    post session_path, params: { email_address: "admin@example.com", password: "first password" }
    assert_redirected_to root_path

    post session_path, params: { email_address: "other@example.com", password: "other password" }
    assert_redirected_to new_session_path
  end

  test "creates no user when a user exists, even a deactivated one" do
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    [ { email: "admin@example.com", password: "first password" }, {}, { email: "admin@example.com" } ].each do |variables|
      assert_equal [ "", "", true ], seed(**variables)
    end

    post session_path, params: { email_address: "admin@example.com", password: "first password" }
    assert_redirected_to new_session_path
  end

  test "creates no user, and tells the operator which variables to set, when neither is set" do
    [ {}, { email: "", password: "" } ].each do |variables|
      assert_equal [ "No user exists. Set POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD, and run bin/rails db:seed to create the first user.\n", "", true ], seed(**variables)
    end

    assert_empty User.all
  end

  {
    "only the email address" => [ { email: "admin@example.com" }, "Set both POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD." ],
    "only the password" => [ { password: "first password" }, "Set both POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD." ],
    "a short password" => [ { email: "admin@example.com", password: "hunter2" }, "Password is too short (minimum is 12 characters)." ],
    "an invalid email address" => [ { email: "admin", password: "first password" }, "Email address is invalid." ]
  }.each do |problem, (variables, message)|
    test "fails on #{problem} and does not print the password" do
      assert_equal [ "", "Cannot create the first user. #{message}\n", false ], seed(**variables)
      assert_empty User.all
    end
  end

  private
    # Returns what bin/rails db:seed prints to stdout and to stderr, and whether it succeeds.
    def seed(email: nil, password: nil)
      original = ENV.to_h
      ENV.update("POSTIE_ADMIN_EMAIL" => email, "POSTIE_ADMIN_PASSWORD" => password)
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
