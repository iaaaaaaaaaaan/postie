require "test_helper"
require "rake"

class UsersTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("users:password_link")
    User.destroy_all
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
