require "test_helper"
require "test_helpers/slack_test_helper"

# libpq keeps a buffer as large as the largest value that a connection sent or read, so a connection that took a large body
# starts again. A test in a transaction would keep its connection.
class LargeBodyConnectionTest < ActionDispatch::IntegrationTest
  include SlackTestHelper

  self.use_transactional_tests = false

  setup do
    @source = sources(:github)
    @last_event, @last_destination = Event.maximum(:id).to_i, Destination.maximum(:id).to_i
  end

  teardown do
    Destination.where("id > ?", @last_destination).delete_all
    Delivery.where("event_id > ?", @last_event).delete_all
    Event.where("id > ?", @last_event).delete_all
    sign_out
  end

  test "the connection that stored a large webhook starts again, and one that stored a small webhook stays" do
    stub_const(Transform, :LARGE_EVENT, 1.kilobyte) do
      stayed = [ "{}", %({"note":"#{"x" * 1.kilobyte}"}) ].map do |body|
        connection = ApplicationRecord.lease_connection.raw_connection
        post hook_path(@source.token), params: body, headers: { "CONTENT_TYPE" => "application/json" }

        assert_response :accepted
        ApplicationRecord.lease_connection.raw_connection.equal?(connection)
      end

      assert_equal [ true, false ], stayed
    end
  end

  test "the connection that read a large download starts again" do
    sign_in_as users(:one)
    event = @source.events.create!(headers: {}, body: %({"note":"#{"x" * 1.kilobyte}"}))
    connection = ApplicationRecord.lease_connection.raw_connection

    stub_const(Transform, :LARGE_EVENT, 1.kilobyte) { get event_body_path(event) }

    assert_response :success
    assert_not ApplicationRecord.lease_connection.raw_connection.equal?(connection)
  end

  test "the connection of a large delivery starts again" do
    slack = start_slack
    connect @source, "#{slack.url}/services/deploys"
    delivery = @source.events.create!(headers: {}, body: "{}").deliveries.sole
    connection = ApplicationRecord.lease_connection.raw_connection

    LargeDeliveryJob.perform_now(delivery.id)

    assert_not ApplicationRecord.lease_connection.raw_connection.equal?(connection)
    assert_equal [ "delivered", 1 ], [ delivery.reload.status, slack.messages.size ]
  end
end
