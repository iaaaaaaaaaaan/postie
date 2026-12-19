require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"

class ConversationConcurrencyTest < ActiveSupport::TestCase
  include EndpointTestHelper
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    @gate = Queue.new
    @endpoint = start_endpoint { |request| [ 200, {}, [ { event_id: "$#{JSON.parse(request.body)["body"]}:example.org", gate: @gate.pop }.to_json ] ] }
    destination = Destination::Matrix.create!(name: "deploys", homeserver: @endpoint.url, room_id: "!a:example.org", access_token: "token")
    transform = { "mode" => "javascript", "code" => "return { text: body.text }", "thread" => "body.pr" }
    @connection = Connection.create!(source: sources(:shop), destination:, transform:)
  end

  teardown do
    @gate.close
    @connection.destroy!
    sources(:shop).events.destroy_all
  end

  test "of two first messages at the same moment, one starts the thread and the other joins it" do
    assert_second_waits_and_joins
  end

  test "two messages at the same moment do the same when an earlier one did not arrive" do
    Conversation.create!(connection: @connection, key: Conversation.send(:key_of, @connection, "45"))
    assert_second_waits_and_joins
  end

  test "once a thread is there, its follow-ups do not wait for each other" do
    @gate << true
    send_message("first").value
    @endpoint.requests.clear

    followers = %w[ a b ].map { send_message(it) }
    2.times { assert @endpoint.requests.pop(timeout: 5), "a follow-up waits for the other one" }
    2.times { @gate << true }
    followers.each(&:value)

    assert Delivery.where(connection: @connection).all?(&:delivered?)
  end

  private
    def assert_second_waits_and_joins
      first = send_message("first")
      sent = @endpoint.requests.pop(timeout: 5)
      second = send_message("second")
      wait_until_blocked 1
      assert_empty @endpoint.requests

      2.times { @gate << true }
      [ first, second ].each(&:value)

      assert_nil JSON.parse(sent.body)["m.relates_to"]
      assert_equal "$first:example.org", JSON.parse(@endpoint.requests.pop(true).body).dig("m.relates_to", "event_id")
      assert_equal [ "$first:example.org" ], Conversation.pluck(:root)
    end

    def send_message(text)
      delivery = sources(:shop).events.create!(headers: {}, body: { pr: 45, text: }.to_json).deliveries.sole

      Thread.new { DeliveryJob.perform_now(delivery.id) }
    end
end
