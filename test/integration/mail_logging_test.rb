require "test_helper"

class MailLoggingTest < ActionDispatch::IntegrationTest
  test "an invitation is delivered, and neither its link nor its address is in the log of production" do
    sign_in_as users(:one)

    log = capture_log do
      Rails.logger.with(level: Logger::INFO) do
        without_sso { perform_enqueued_jobs { post users_path, params: { user: { email_address: "private@example.com" } } } }
      end
    end

    mail = ActionMailer::Base.deliveries.sole
    assert_equal [ "private@example.com" ], mail.to
    assert_match(/Performed MailDeliveryJob/, log)
    assert_no_match(/private|#{Regexp.escape(mail.text_part.decoded[%r{/passwords/\S+}])}/, log)
  end
end
