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

  test "changes no email address when there is no owner, and points to the seeds, which make it" do
    User.create!(email_address: "ada@example.com")

    exit = assert_raises(SystemExit) { execute("users:owner_email", "EMAIL" => "ops@example.com") }

    assert_equal "Cannot change the email address of the owner. No owner exists. Create it with bin/rails db:seed.", exit.message
    assert_equal [ "ada@example.com" ], User.pluck(:email_address)
  end

  test "makes another user the owner, who then gets a link for a password also under SSO" do
    owner = User.create!(email_address: "dana@example.com", owner: true, password: "a long password")
    ada = User.create!(email_address: "ada@example.com")

    output = execute("users:make_owner", "EMAIL" => "Ada@example.com")

    assert_match(/\Aada@example\.com is the owner now, and signs in with a password\.$/, output)
    assert_equal [ false, true ], [ owner, ada ].map { |user| user.reload.owner? }
    assert_equal "postie gave the ownership of postie to ada@example.com", Change.last.sentence
    assert_equal ada, User.find_by_password_reset_token(password_link("ada@example.com")[%r{/passwords/(.+)/edit}, 1])
  end

  test "makes nobody the owner who cannot be it, and says why" do
    User.create!(email_address: "old@example.com", deactivated_at: Time.current)
    assert_match(/No owner exists/, refusal_of("old@example.com"))

    User.create!(email_address: "dana@example.com", owner: true)
    assert_match(/Set EMAIL to the email address of an active user/, refusal_of("old@example.com"))
    assert_match(/Set EMAIL to the email address of an active user/, refusal_of(nil))
    assert_match(/dana@example\.com is the owner\./, refusal_of("dana@example.com"))
  end

  private
    def refusal_of(email)
      assert_raises(SystemExit) { execute("users:make_owner", "EMAIL" => email) }.message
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
