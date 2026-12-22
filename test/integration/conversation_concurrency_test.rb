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
    @endpoint = start_endpoint { |request| [ 200, {}, [ { event_id: "$#{JSON.parse(request.body)["body"]}:example.org", gate: @gate.pop }.to_json ] ] }
    destination = Destination::Matrix.create!(name: "deploys", homeserver: @endpoint.url, room_id: "!a:example.org", access_token: "token")
    transform = { "mode" => "javascript", "code" => "return { text: body.text }", "thread" => "body.pr" }
    @connection = Connection.create!(source: sources(:shop), destination:, transform:)
  end

  teardown do
    @gate.close
    [ Conversation, Connection ].each(&:destroy_all)
    sources(:shop).events.destroy_all
  end

  test "of two first messages at the same moment, one starts the thread and the other joins it" do
    assert_second_waits_and_joins
  end

  test "two messages at the same moment do the same when an earlier one did not arrive" do
    Conversation.create!(connection: @connection, key: Conversation.send(:key_of, @connection, "45"))
    assert_second_waits_and_joins
  end

  test "a line that moves on to a follow-up while the first message has no answer yet waits for it, and joins" do
    first = send_message("first")
    sent = @endpoint.requests.pop(timeout: 5)
    @connection.destination.update_columns(health: "catching_up")
    receive "second"
    @connection.destination.line_up
    turn = Thread.new { LineJob.perform_now(@connection.destination_id) }
    wait_until_blocked 1
    assert_empty @endpoint.requests

    2.times { @gate << true }
    [ first, turn ].each(&:value)

    assert_joins sent, "first"
  end

  test "with several workers, a line keeps its order and each value its one thread" do
    under_way, most, got = 0, 0, []
    lock = Mutex.new
    endpoint = start_endpoint do |request|
      message = JSON.parse(request.body)
      lock.synchronize { most = [ most, under_way += 1 ].max }
      sleep 0.02
      lock.synchronize { under_way -= 1 and got << [ message["body"], message.dig("m.relates_to", "event_id") ] }
      [ 200, {}, [ { event_id: "$#{message["body"]}" }.to_json ] ]
    end
    destination = @connection.destination
    destination.update!(homeserver: endpoint.url, access_token: "secret_token")
    destination.update_columns(health: "catching_up")
    deliveries = %w[ a b c d e f ].zip([ 45, 46 ].cycle).map { |text, pr| receive(text, pr:) }
    destination.line_up

    4.times.map do |worker|
      Thread.new do
        Timeout.timeout(20) do
          while Delivery.where(id: deliveries).pending.any?
            worker.even? ? LineJob.perform_now(destination.id) : DeliveryJob.perform_now(deliveries.sample.id)
          end
        end
      end
    end.each(&:value)

    assert_equal [ [ "a", nil ], [ "b", nil ], [ "c", "$a" ], [ "d", "$b" ], [ "e", "$a" ], [ "f", "$b" ] ], got
    assert_equal 1, most, "requests at a time"
    assert_equal %w[ $a $b ], Conversation.order(:root).pluck(:root)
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

  # Also once the issue is there, since someone can delete it, and then two events would each open a new one. A line sends
  # one at a time, but a slow turn can still be on its way when the next one starts.
  test "events of one issue take turns, so of two first ones at the same moment one opens it and the other comments on it" do
    issues = []
    tracker = start_endpoint do |request|
      @gate.pop if request.method == "POST"
      issues << JSON.parse(request.body).merge(number: 1, created_at: Time.current.iso8601) if request.method == "POST" && request.path.end_with?("/issues")
      [ 200, {}, [ (request.method == "GET" ? (request.path.include?("/comments") ? [] : issues) : { number: 1 }).to_json ] ]
    end
    open_issues_for @connection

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

  # The deletion waits for the delivery, and the first message needs its connection or its tracker for a conversation.
  {
    "a connection" => ->(connection) { connection },
    "a destination" => ->(connection) { connection.destination },
    "a tracker" => ->(connection) { open_issues_for(connection) and connection.destination }
  }.each do |name, deleted|
    test "a person can delete #{name} while the transform of a first message runs, and then it does not go out" do
      record = instance_exec(@connection, &deleted)
      delivery = receive("first")

      stub_const(Destination::GithubIssues, :API, @endpoint.url) do
        with_gated_transform do |started|
          job = Thread.new { delivery.deliver }
          assert started.pop(timeout: 5)
          deletion = Thread.new { record.class.find(record.id).destroy! }
          wait_until_blocked 1
          3.times { @gate << true }

          assert_nil job.value
          assert deletion.value
        end
      end

      assert_empty @endpoint.requests
      assert_not Delivery.exists?(delivery.id)
    end
  end

  test "a deletion waits for a first message that is on its way" do
    message = send_message("first")
    assert @endpoint.requests.pop(timeout: 5)
    deletion = Thread.new { Connection.find(@connection.id).destroy! }
    wait_until_blocked 1
    2.times { @gate << true }

    [ message, deletion ].each(&:value)
    assert_empty Conversation.all
  end

  test "Send test waits only a moment for its turn at an issue" do
    tracker = start_endpoint { |request| [ 200, {}, [ (request.method == "GET" ? [] : { number: 1, id: 1, gate: @gate.pop }).to_json ] ] }
    destination = Destination::GithubIssues.create!(name: "billing", repository: "acme/billing", token: "github_pat_11ACMEsecret00")
    @connection.update!(destination:, transform: { "mode" => "javascript", "code" => "return { title: body.text, body: body.text, key: body.pr }" })

    stub_const(Destination::GithubIssues, :API, tracker.url) do
      delivery = receive("first")
      first = Thread.new { delivery.deliver }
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
    def open_issues_for(connection)
      destination = Destination::GithubIssues.create!(name: "billing", repository: "acme/billing", token: "github_pat_11ACMEsecret00")
      connection.update!(destination:, transform: { "mode" => "javascript", "code" => "return { body: body.text, key: body.pr }" })
    end

    # Yields a queue that says when the transform of a delivery has started. It ends with the next token of @gate.
    def with_gated_transform
      run, gate, started = Transform.method(:run_events), @gate, Queue.new
      Transform.define_singleton_method(:run_events) { |*args, **options| started << true and gate.pop and run.call(*args, **options) }
      yield started
    ensure
      Transform.define_singleton_method(:run_events, run)
    end

    def assert_second_waits_and_joins
      first = send_message("first")
      sent = @endpoint.requests.pop(timeout: 5)
      second = send_message("second")
      wait_until_blocked 1
      assert_empty @endpoint.requests

      2.times { @gate << true }
      [ first, second ].each(&:value)

      assert_joins sent, "first"
    end

    def assert_joins(sent, root)
      assert_nil JSON.parse(sent.body)["m.relates_to"]
      assert_equal "$#{root}:example.org", JSON.parse(@endpoint.requests.pop(true).body).dig("m.relates_to", "event_id")
      assert_equal [ "$#{root}:example.org" ], Conversation.pluck(:root)
    end

    def send_message(text)
      delivery = receive(text)

      Thread.new { DeliveryJob.perform_now(delivery.id) }
    end

    def receive(text, pr: 45)
      sources(:shop).events.create!(headers: {}, body: { pr:, text: }.to_json).deliveries.sole
    end
end
