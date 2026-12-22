require "test_helper"

class PasswordsMailerTest < ActionMailer::TestCase
  test "reset mails a link that sets the password of the user" do
    user = users(:no_password)
    mail = without_sso { PasswordsMailer.reset(user).message }

    assert_equal "Set your Postie password", mail.subject
    assert_equal [ "no-password@example.com" ], mail.to

    [ mail.text_part, mail.html_part ].each do |part|
      token = part.decoded[%r{http://example\.com/passwords/(.+)/edit}, 1]

      assert_equal user, User.find_by_password_reset_token(token)
      assert_includes part.decoded, "The link works once, within 24 hours."
    end
  end

  test "reset without a user mails nothing" do
    assert_no_emails { PasswordsMailer.reset(nil).deliver_now }
  end

  test "with SSO on, reset mails the owner alone" do
    assert_no_emails { PasswordsMailer.reset(users(:two)).deliver_now }
    assert_emails(1) { PasswordsMailer.reset(users(:one)).deliver_now }
  end
end
