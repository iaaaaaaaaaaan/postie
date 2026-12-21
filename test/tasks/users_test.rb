require "test_helper"
require "rake"

class UsersTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("users:password_link")
    User.destroy_all
  end

  test "prints a password link of a user" do
    user = User.create!(email_address: "ada@example.com")

    token = without_sso { password_link("Ada@example.com") }[%r{\A/passwords/(.+)/edit\n\z}, 1]

    assert_equal user, User.find_by_password_reset_token(token)
  end

  test "with SSO on, prints a password link of the owner, and of nobody else" do
    owner = User.create!(email_address: "owner@example.com", owner: true)
    User.create!(email_address: "ada@example.com")

    token = password_link("owner@example.com")[%r{\A/passwords/(.+)/edit\n\z}, 1]
    assert_equal owner, User.find_by_password_reset_token(token)

    error = assert_raises(SystemExit) { password_link("ada@example.com") }
    assert_not error.success?
    assert_equal "Cannot print a password link. ada@example.com signs in with SSO.", error.message
  end

  test "prints no password link when no active user has the email address" do
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)

    [ "old@example.com", "missing@example.com", "", nil ].each do |email|
      error = assert_raises(SystemExit) { password_link(email) }

      assert_not error.success?
      assert_equal "Cannot print a password link. Set EMAIL to the email address of an active user.", error.message
    end
  end

  test "changes the email address of the owner, which ends the password links to the old one" do
    owner = User.create!(email_address: "ops@example.com", owner: true, password: "a long password")
    token = owner.password_reset_token

    assert_equal "The owner's email address is now postie-owner@example.com. Print a password link with bin/rails users:password_link EMAIL=postie-owner@example.com\n",
      execute("users:owner_email", "EMAIL" => "Postie-Owner@example.com")

    assert_equal "postie-owner@example.com", owner.reload.email_address
    assert_nil User.find_by_password_reset_token(token)
    assert owner.authenticate("a long password")
  end

  {
    "no EMAIL" => [ nil, "Email address is invalid" ],
    "an address that is not one" => [ "ops", "Email address is invalid" ],
    "the address of another user" => [ "ada@example.com", "Email address has already been taken" ]
  }.each do |problem, (email, error)|
    test "changes no email address of the owner with #{problem}" do
      User.create!(email_address: "ops@example.com", owner: true)
      User.create!(email_address: "ada@example.com")

      exit = assert_raises(SystemExit) { execute("users:owner_email", "EMAIL" => email) }

      assert_not exit.success?
      assert_equal "Cannot change the email address of the owner. #{error}.", exit.message
      assert User.exists?(email_address: "ops@example.com", owner: true)
    end
  end

  test "changes no email address when there is no owner" do
    exit = assert_raises(SystemExit) { execute("users:owner_email", "EMAIL" => "ops@example.com") }
    assert_equal "Cannot change the email address of the owner. No owner exists. Create it with bin/rails db:seed.", exit.message

    # A postie whose users were all deactivated when the owner came gets none, and the seeds make no user where one exists.
    User.create!(email_address: "ada@example.com", deactivated_at: Time.current)
    exit = assert_raises(SystemExit) { execute("users:owner_email", "EMAIL" => "ops@example.com") }
    assert_equal "Cannot change the email address of the owner. No owner exists.", exit.message
  end

  private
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
