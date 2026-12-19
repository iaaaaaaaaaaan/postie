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

  # Also once the issue is there, since someone can delete it, and then two events would each open a new one.
  test "events of one issue take turns, so of two first ones at the same moment one opens it and the other comments on it" do
    issues = []
    tracker = start_endpoint do |request|
      @gate.pop if request.method == "POST"
      issues << JSON.parse(request.body).merge(number: 1, created_at: Time.current.iso8601) if request.method == "POST" && request.path.end_with?("/issues")
      [ 200, {}, [ (request.method == "GET" ? (request.path.include?("/comments") ? [] : issues) : { number: 1 }).to_json ] ]
    end
    destination = Destination::GithubIssues.create!(name: "billing", repository: "acme/billing", token: "github_pat_11ACMEsecret00")
    @connection.update!(destination:, transform: { "mode" => "javascript", "code" => "return { body: body.text, key: body.pr }" })

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      [ %w[ first second ], %w[ third fourth ] ].each do |pair|
        first = send_message(pair.first)
        Timeout.timeout(5) { sleep 0.01 until @gate.num_waiting == 1 }
        second = send_message(pair.last)
        wait_until_blocked 1
        2.times { @gate << true }
        [ first, second ].each(&:value)
      end
    end

    assert_equal [ "/issues", *[ "/1/comments" ] * 3 ], Array.new(tracker.requests.size) { tracker.requests.pop }.select { it.method == "POST" }.map { it.path[%r{(/issues|/1/comments)\z}] }
  ensure
    Conversation.where(destination:).destroy_all
  end

  test "Send test waits only a moment for its turn at an issue" do
    tracker = start_endpoint { |request| [ 200, {}, [ (request.method == "GET" ? [] : { number: 1, id: 1, gate: @gate.pop }).to_json ] ] }
    destination = Destination::GithubIssues.create!(name: "billing", repository: "acme/billing", token: "github_pat_11ACMEsecret00")
    @connection.update!(destination:, transform: { "mode" => "javascript", "code" => "return { title: body.text, body: body.text, key: body.pr }" })

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      first = send_message("first")
      Timeout.timeout(5) { sleep 0.01 until @gate.num_waiting == 1 }

      test = stub_const(TestDelivery, :TURN_LIMIT, 0.2.seconds) do
        Timeout.timeout(4) { TestDelivery.new(destination:, event: sources(:shop).events.last, transform: @connection.transform).deliver }
      end
      assert_equal [ "error", "Another message is on its way to the same issue. Try again in a moment." ], [ test.status, test.text ]

      @gate << true
      first.value
    end
    assert Delivery.where(connection: @connection).sole.delivered?
  ensure
    Conversation.where(destination:).destroy_all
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
