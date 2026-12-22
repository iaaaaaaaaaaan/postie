require "test_helper"

class OwnerMailerTest < ActionMailer::TestCase
  test "signed_in tells the address of the owner when and from where someone signed in, and how to end it" do
    mail = OwnerMailer.signed_in(users(:one), Time.utc(2026, 12, 22, 9, 30), "203.0.113.7", "Firefox/150.0")

    assert_equal "Someone signed in to Postie as the owner", mail.subject
    assert_equal [ "one@example.com" ], mail.to

    [ mail.text_part, mail.html_part ].each do |part|
      assert_includes part.decoded, "on December 22, 2026 09:30 UTC, from 203.0.113.7, with Firefox/150.0."
      assert_includes part.decoded, "http://example.com/passwords/new"
      assert_includes part.decoded, "A new password ends every session of the owner."
    end
  end
end
