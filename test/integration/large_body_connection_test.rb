require "test_helper"
require "test_helpers/endpoint_test_helper"

# A connection keeps the values that its prepared statements got last, so a connection that took a large body
# starts again. A test in a transaction would keep its connection.
class LargeBodyConnectionTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  self.use_transactional_tests = false

  setup do
    @source = sources(:github)
    @last_event, @last_destination = Event.maximum(:id).to_i, Destination.maximum(:id).to_i
  end

  teardown do
    Destination.where("id > ?", @last_destination).delete_all
    Delivery.where("event_id > ?", @last_event).delete_all
    Event.where("id > ?", @last_event).delete_all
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

  test "the connection that read large refused bodies to check them starts again" do
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(body: "x" * 1.kilobyte))
    connection = ApplicationRecord.lease_connection.raw_connection

    RecheckRefusedRequestsJob.perform_now(@source.id)

    assert_not ApplicationRecord.lease_connection.raw_connection.equal?(connection)
  ensure
    RefusedRequest.delete_all
    @source.update!(signature_check: nil)
  end

  test "the connection of a large delivery starts again" do
    site = start_endpoint
    Connection.create!(source: @source, destination: forward(url: site.url), transform: Transform.starter("http"))
    delivery = @source.events.create!(headers: {}, body: %({"note":"#{"x" * Transform::LARGE_EVENT}"})).deliveries.sole
    connection = ApplicationRecord.lease_connection.raw_connection

    DeliveryJob.perform_now(delivery.target.id)

    assert_not ApplicationRecord.lease_connection.raw_connection.equal?(connection)
    assert_equal [ "delivered", 1 ], [ delivery.reload.status, site.requests.size ]
  end
end
