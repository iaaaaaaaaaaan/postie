require "test_helper"

class MailLoggingTest < ActionDispatch::IntegrationTest
  test "a mail is delivered, and neither its text nor its address is in the log" do
    sign_in_as users(:one)

    log = capture_log { post destinations_path, params: { kind: "mail", destination: { name: "team", address: "private-channel@example.com" } } }
    assert_redirected_to new_connection_path(destination_id: Destination.find_by!(name: "team"))
    Connection.create!(source: sources(:github), destination: Destination.find_by!(name: "team"), transform: sending("a private note"))
    post hook_path(sources(:github).token), params: +"{}"

    log << capture_log { assert_emails(1) { perform_enqueued_jobs } }

    assert_equal "delivered", Delivery.sole.status
    assert_equal [ "a private note", "a private note" ], ActionMailer::Base.deliveries.last.then { [ it.subject, it.body.decoded ] }
    assert_no_match(/private/, log)
  end
end
