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
    assert_empty Wire::Trouble.all(projects(:main))

    receive_event(@github, { @eng => :retrying })
    assert_equal [ [ @eng, :retrying, 1 ] ], facts
    newest = receive_event(@github, { @eng => :retrying })
    assert_equal [ newest, 503 ], Wire::Trouble.all(projects(:main)).sole.delivery.then { [ it.event, it.last_attempt.response_code ] }
    newest.deliveries.destroy_all

    receive_event(@github, { @deploys => :failed }, at: 8.days.ago)
    receive_event(@github, { @eng => :failed })
    receive_event(@github, { @eng => :failed })
    receive_event(@github, { @eng => :delivered })
    assert_equal [ [ @eng, :failing, 2 ], [ @deploys, :failing, 1 ] ], facts

    @deploys.deliveries.dismiss(by: users(:one))
    assert_equal [ [ @eng, :failing, 2 ] ], facts
  end

  test "an event that arrived and is tried again the second time it goes shows the answer to the second time" do
    first = receive_event(@github, { @eng => :delivered }).deliveries.sole
    again = first.event.deliveries.create!(connection: @eng, resend_of: first, status: :pending)
    again.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 503, response_body: "busy")

    assert_equal [ again, 503 ], Wire::Trouble.all(projects(:main)).sole.delivery.then { [ it, it.last_attempt.response_code ] }
  end

  private
    def facts
      Wire::Trouble.all(projects(:main)).map { [ it.connection, it.health, it.count ] }
    end
end
