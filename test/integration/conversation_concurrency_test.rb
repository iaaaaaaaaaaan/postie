require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"

class ConversationConcurrencyTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    @gate = Queue.new
    @destination = Destination::GithubIssues.create!(name: "billing", repository: "acme/billing", token: "github_pat_11ACMEsecret00")
    @connection = Connection.create!(source: sources(:shop), destination: @destination, transform: { "mode" => "javascript", "code" => "return { body: body.text, key: body.pr }" })
  end

  teardown do
    @gate.close
    [ Conversation, Connection ].each(&:destroy_all)
    sources(:shop).events.destroy_all
  end

  # Also once the issue is there, since someone can delete it, and then two events would each open a new one. A line sends
  # one at a time, but a slow turn can still be on its way when the next one starts.
  test "events of one issue take turns, so of two first ones at the same moment one opens it and the other comments on it" do
    issues = []
    tracker = start_endpoint do |request|
      @gate.pop if request.method == "POST"
      issues << JSON.parse(request.body).merge(number: 1, created_at: Time.current.iso8601) if request.method == "POST" && request.path.end_with?("/issues")
      [ 200, {}, [ (request.method == "GET" ? (request.path.include?("/comments") ? [] : issues) : { number: 1 }).to_json ] ]
    end

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      [ %w[ first second ], %w[ third fourth ] ].each do |pair|
        first, second = pair.map { receive(it) }
        opening = Thread.new { first.deliver }
        Timeout.timeout(5) { sleep 0.01 until @gate.num_waiting == 1 }
        waiting = Thread.new { second.deliver }
        wait_until_blocked 1
        2.times { @gate << true }
        [ opening, waiting ].each(&:value)
      end
    end

    assert_equal [ "/issues", *[ "/1/comments" ] * 3 ], Array.new(tracker.requests.size) { tracker.requests.pop }.select { it.method == "POST" }.map { it.path[%r{(/issues|/1/comments)\z}] }
  end

  # The deletion waits for the delivery, and the first message needs its tracker for a conversation.
  test "a person can delete a tracker while the transform of a first message runs, and then it does not go out" do
    delivery = receive("first")
    tracker = start_endpoint { [ 200, {}, [ "[]" ] ] }

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      with_gated_transform do |started|
        job = Thread.new { delivery.deliver }
        assert started.pop(timeout: 5)
        deletion = Thread.new { Destination.find(@destination.id).destroy! }
        wait_until_blocked 1
        @gate << true

        assert_nil job.value
        assert deletion.value
      end
    end

    assert_empty tracker.requests
    assert_not Delivery.exists?(delivery.id)
  end

  test "Send test waits only a moment for its turn at an issue" do
    tracker = start_endpoint { |request| [ 200, {}, [ (request.method == "GET" ? [] : { number: 1, id: 1, gate: @gate.pop }).to_json ] ] }

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      delivery = receive("first")
      first = Thread.new { delivery.deliver }
      Timeout.timeout(5) { sleep 0.01 until @gate.num_waiting == 1 }

      test = stub_const(TestDelivery, :TURN_LIMIT, 0.2.seconds) do
        Timeout.timeout(4) { TestDelivery.new(destination: @destination, event: sources(:shop).events.last, transform: @connection.transform).deliver }
      end
      assert_equal [ "error", "Another message is on its way to the same issue. Try again in a moment." ], [ test.status, test.text ]

      @gate << true
      first.value
    end
    assert Delivery.where(connection: @connection).sole.delivered?
  end

  private
    # Yields a queue that says when the transform of a delivery has started. It ends with the next token of @gate.
    def with_gated_transform
      run, gate, started = Transform.method(:run_events), @gate, Queue.new
      Transform.define_singleton_method(:run_events) { |*args, **options| started << true and gate.pop and run.call(*args, **options) }
      yield started
    ensure
      Transform.define_singleton_method(:run_events, run)
    end

    def receive(text)
      sources(:shop).events.create!(headers: {}, body: { pr: 45, text: }.to_json).deliveries.sole
    end
end
