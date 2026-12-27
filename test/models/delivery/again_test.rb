require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class Delivery::AgainTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include DeliveryTestHelper
  include EndpointTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @answer, @ids = 200, []
    @endpoint = start_endpoint { |request| @ids << request.headers["webhook-id"]; [ @answer, {}, [] ] }
    @connection = Connection.create!(source: sources(:github), destination: forward(url: @endpoint.url), transform: Transform.starter("http"))
  end

  test "one that failed goes again with the ID that it had, and keeps who asked" do
    @answer = 404
    delivery = receive
    @answer = 200

    assert_equal 1, send_again(delivery, by: users(:two))
    assert_equal [ "postie-#{delivery.id}" ] * 2, @ids
    assert_equal [ "delivered", users(:two) ], [ delivery.reload.status, delivery.resent_by ]
    assert delivery.resent_at
  end

  test "one that arrived goes a second time as a delivery of its own, once for two people who ask" do
    delivery = receive

    assert_equal 1, Delivery.where(id: delivery).send_second_time(by: users(:one))
    assert_equal 0, Delivery.where(id: delivery).send_second_time(by: users(:two))
    send_due

    assert_equal [ "postie-#{delivery.id}", "postie-#{delivery.resend.id}" ], @ids
    assert_equal [ delivery.resend ], delivery.event.deliveries.newest
    assert_equal users(:one), delivery.resend.resent_by

    assert_equal 1, Delivery.where(id: delivery.resend).send_second_time(by: users(:two)), "what a person sees now can go a third time"
  end

  test "one that is not as a person saw it stays as it is" do
    arrived, waiting = receive, receive(answer: 503)

    assert_equal 0, Delivery.where(id: [ arrived, waiting ]).send_again(by: users(:one))
    assert_equal 0, Delivery.where(id: waiting).send_second_time(by: users(:one))
    assert_nil arrived.reload.resent_at
  end

  test "one that goes again has its 3 days from then, and a person who dismissed it changed their mind" do
    @answer = 404
    delivery = receive
    Delivery.where(id: delivery).dismiss(by: users(:one))
    assert_equal [ "dismissed", users(:one) ], [ delivery.reload.status, delivery.dismissed_by ]

    travel 5.days
    @answer = 200
    send_again(delivery, by: users(:two))
    assert_equal [ "delivered", nil, nil ], delivery.reload.values_at(:status, :dismissed_at, :dismissed_by_id)
  end

  test "one that was skipped goes again without the reason of then" do
    @connection.update!(transform: { steps: [] })
    delivery = receive
    assert_equal [ "skipped", "The steps ended without a Send, so postie sent nothing." ], delivery.values_at(:status, :skip_reason)

    @connection.update!(transform: Transform.starter("http"))
    send_again(delivery, by: users(:one))
    assert_equal [ "delivered", nil ], delivery.reload.values_at(:status, :skip_reason)
  end

  test "one that waits to go again no longer says what was wrong" do
    @connection.update!(transform: posting({ path: "body.missing" }))
    delivery = receive
    assert_equal [ "failed", "The body is empty." ], delivery.values_at(:status, :last_error)

    Delivery.where(id: delivery).send_again(by: users(:one))
    assert_equal [ "pending", nil ], delivery.reload.values_at(:status, :last_error)
  end

  test "an event whose copy arrived does not go again, and nobody has to decide about it" do
    @answer = 404
    delivery = receive
    delivery.event.update_columns(sender_id: "evt_1")
    @answer = 200
    copy = sources(:github).events.create!(body: "{}", headers: {}, sender_id: "evt_1")
    copy.send_anyway
    send_due

    assert_equal 0, Delivery.where(id: delivery).send_again(by: users(:one))
    assert_equal [ "dismissed", nil ], delivery.reload.values_at(:status, :dismissed_by_id)
  end

  test "a copy that is held back keeps nothing from going" do
    @answer = 404
    delivery = receive
    delivery.event.update_columns(sender_id: "evt_1")
    sources(:github).events.create!(body: "{}", headers: {}, sender_id: "evt_1")
    @answer = 200

    assert_equal 1, send_again(delivery, by: users(:one))
    assert delivery.reload.delivered?
  end

  private
    def receive(answer: @answer)
      @answer, before = answer, @answer
      sources(:github).events.create!(body: "{}", headers: {}).deliveries.sole.tap { run_due_jobs }.reload
    ensure
      @answer = before
    end

    def send_again(delivery, by:)
      Delivery.where(id: delivery).send_again(by:).tap { send_due }
    end

    def send_due
      @connection.destination.reload.line_up
      run_jobs_for 10.seconds
    end
end
