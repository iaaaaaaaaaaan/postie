require "test_helper"
require "test_helpers/delivery_test_helper"

class Cause::CheckTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    @delivery = receive_event(sources(:github), { connect(sources(:github)) => :failed }).deliveries.sole
    travel 1.minute
    @check = @delivery.cause.checks.create!(user: users(:one), delivery: @delivery)
  end

  test "the message of a check may have arrived when no answer came to its try" do
    try error: "Slack did not answer in time."
    @check.stop("Slack did not answer in time.")

    assert @check.may_have_arrived?
  end

  test "the message of a check may have arrived when postie stopped before the answer" do
    assert_not @check.may_have_arrived?, "it still runs"

    @check.stop(Cause::Check::STOPPED)
    assert @check.may_have_arrived?
  end

  test "the message of a check that the destination refused did not arrive" do
    try response_code: 500, response_body: ""
    @check.stop("Slack answered 500 Internal Server Error.")

    assert_not @check.may_have_arrived?
  end

  test "a try from before the check began says nothing about its message, and the delivery may have arrived all the same" do
    @delivery.attempts.sole.update!(response_code: nil, response_body: nil, error: "Slack did not answer in time.")
    @check.stop("None of its events makes a message now, so nothing went out.")

    assert_not @check.may_have_arrived?
    assert_equal @delivery.connection.destination, @delivery.answer_lost_at
    assert_nil receive_event(sources(:github), { @delivery.connection => :failed }).deliveries.sole.answer_lost_at, "Slack answered it"
  end

  private
    def try(**answer)
      @delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", **answer)
    end
end
