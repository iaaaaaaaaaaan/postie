require "test_helper"
require "rake"

class UsersTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("users:create_first")
    User.destroy_all
  end

  test "creates the first user, once" do
    assert_equal "Created the first user, admin@example.com.\n", create_first(email: "admin@example.com", password: "first password")
    assert_empty create_first(email: "other@example.com", password: "other password")

    assert_equal [ "admin@example.com" ], User.pluck(:email_address)
    assert User.first.authenticate("first password")
  end

  test "does nothing when a user exists, even a deactivated one" do
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    assert_empty create_first(email: "admin@example.com", password: "first password")
    assert_empty create_first
    assert_empty create_first(email: "admin@example.com")

    assert_equal [ "old@example.com" ], User.pluck(:email_address)
  end

  test "tells the operator which variables to set" do
    [ {}, { email: "", password: "" } ].each do |variables|
      output = create_first(**variables)

      assert_equal 1, output.lines.size
      assert_includes output, "POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD"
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
      error = assert_raises(SystemExit) { create_first(**variables) }

      assert_not error.success?
      assert_equal "Cannot create the first user. #{message}", error.message
      assert_empty User.all
    end
  end

  test "prints a password link of a user" do
    user = User.create!(email_address: "ada@example.com")

    token = password_link("Ada@example.com")[%r{\A/passwords/(.+)/edit\n\z}, 1]

    assert_equal user, User.find_by_password_reset_token(token)
  end

  test "prints no password link when no active user has the email address" do
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    [ "old@example.com", "missing@example.com", "", nil ].each do |email|
      error = assert_raises(SystemExit) { password_link(email) }

      assert_not error.success?
      assert_equal "Cannot print a password link. Set EMAIL to the email address of an active user.", error.message
    end
  end

  private
    def create_first(email: nil, password: nil)
      execute "users:create_first", "POSTIE_ADMIN_EMAIL" => email, "POSTIE_ADMIN_PASSWORD" => password
    end

    def password_link(email)
      execute "users:password_link", "EMAIL" => email
    end

    def execute(task, variables)
      original = ENV.to_h
      ENV.update(variables)
      output, _ = capture_io { Rake::Task[task].execute }
      output
    ensure
      ENV.replace(original)
    end
end
