require "test_helper"
require "test_helpers/delivery_test_helper"

class Wire::TroubleTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    @github = sources(:github)
    @eng, @deploys = connect(@github, "eng"), connect(@github, "deploys")
  end

  test "a connection is in trouble until a person decided about what failed, and while one is tried again" do
    receive_event(@github, { @eng => :delivered, @deploys => :queued })
    assert_empty Wire::Trouble.all

    receive_event(@github, { @eng => :retrying })
    assert_equal [ [ @eng, :retrying, 1 ] ], facts

    receive_event(@github, { @deploys => :failed }, at: 8.days.ago)
    receive_event(@github, { @eng => :failed })
    newest = receive_event(@github, { @eng => :failed })
    receive_event(@github, { @eng => :delivered })
    assert_equal [ [ @eng, :failing, 2 ], [ @deploys, :failing, 1 ] ], facts
    assert_equal [ newest, 404 ], Wire::Trouble.all.first.delivery.then { [ it.event, it.last_attempt.response_code ] }

    @deploys.deliveries.dismiss(by: users(:one))
    assert_equal [ [ @eng, :failing, 2 ] ], facts
  end

  test "an event that arrived and then failed the second time it went shows the answer to the second time" do
    first = receive_event(@github, { @eng => :delivered }).deliveries.sole
    again = first.event.deliveries.create!(connection: @eng, resend_of: first, status: :failed)
    again.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 404, response_body: "no_service")

    assert_equal [ again, 404 ], Wire::Trouble.all.sole.delivery.then { [ it, it.last_attempt.response_code ] }
  end

  private
    def facts
      Wire::Trouble.all.map { [ it.connection, it.health, it.count ] }
    end
end
