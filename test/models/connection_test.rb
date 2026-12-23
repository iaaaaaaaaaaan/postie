require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class ConnectionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include QueueTestHelper

  test "two connections can join the same source and destination" do
    2.times { create_connection }

    assert_equal 2, sources(:github).connections.count
  end

  test "a connection is made once, and one that sends another message, or bundles another way, is another one" do
    first = made(transform: sending("Hello").to_json)

    assert_equal first, made(transform: sending("Hello").to_json)
    first.pause
    assert_equal first, made(transform: sending("Hello"))
    [ { transform: sending("Paid") }, { source: sources(:shop) }, { bundle_over: 5 } ].each { |other| assert_not_equal first, made(**other) }
    assert_equal 4, Connection.count
  end

  test "a connection that is about to be deleted can be made again" do
    first = made
    first.delete_later

    assert_not_equal first, second = made
    assert_equal second, made
  end

  test "the flow comes as JSON from the editor" do
    connection = Connection.new(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello").to_json)

    assert connection.valid?
    assert_equal sending("Hello"), connection.transform
  end

  {
    "nothing" => [ nil, 'Transform is invalid. A transform is { "mode": "visual", "steps": [...] } or { "mode": "javascript", "code": "..." }.' ],
    "text that is not JSON" => [ "{", 'Transform is invalid. A transform is { "mode": "visual", "steps": [...] } or { "mode": "javascript", "code": "..." }.' ],
    "a step after Send" => [ { "mode" => "visual", "steps" => sending("a")["steps"] * 2 }, "Transform is invalid. A Send ends the run, so no step can follow it." ],
    "a format postie does not know" => [ sending("a").tap { it["steps"][0]["fields"]["text"] = [ { "t" => "value", "value" => { "path" => "body", "fns" => [ { "fn" => "eval" } ] } } ] }, 'Transform is invalid. "eval" is not a format for Slack.' ]
  }.each do |problem, (transform, message)|
    test "a flow with #{problem} is refused" do
      connection = Connection.new(source: sources(:github), destination: destinations(:deploys), transform:)

      assert connection.invalid?
      assert_equal [ message ], connection.errors.full_messages
    end
  end

  %i[ source destination ].each do |owner|
    test "deleting a #{owner} deletes its connections, and no others" do
      create_connection
      other = create_connection(source: sources(:shop), destination: Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts"))

      { source: sources(:github), destination: destinations(:deploys) }.fetch(owner).destroy!

      assert_equal [ other ], Connection.all
    end
  end

  test "the deliveries of a paused connection wait, for as long as it takes, and go oldest first once it goes on" do
    freeze_time
    connection = connect_to(endpoint = start_endpoint)
    receive 1
    run_due_jobs
    connection.pause
    receive 2..4
    run_due_jobs

    travel 10.days
    Delivery.recover
    run_due_jobs
    assert_equal 1, endpoint.requests.size
    assert_equal [ :paused ] * 3, Delivery.pending.map(&:wait)

    connection.resume
    run_jobs_for 1.second

    assert_equal [ 1, 2, 3, 4 ], numbers_at(endpoint)
    assert_equal 4, connection.deliveries.delivered.count
  end

  test "what waited for a paused connection has 3 days from when it goes on" do
    freeze_time
    connection = connect_to(start_endpoint { [ 503, {}, [] ] })
    connection.pause
    receive 1..3
    travel 10.days
    give_up_at = 3.days.from_now
    connection.resume
    run_due_jobs

    assert_equal [ give_up_at ] * 3, Delivery.waiting.map(&:give_up_at)
    assert connection.destination.reload.down?
    assert_equal [ :down ] * 3, Delivery.pending.map(&:wait)

    travel 3.days + 1.second
    run_due_jobs
    assert_equal 3, Delivery.failed.count
  end

  test "its backlog waits first for what holds all of it, then for tries of its own, then for its burst or its turn" do
    connection = create_connection
    burst = Connection::Backlog.new(count: 2, burst_at: 1.minute.from_now)

    assert_nil connection.wait(Connection::Backlog::NONE)
    assert_equal :in_line, connection.wait(burst)
    assert_equal :retrying, connection.wait(burst, retrying: 1)
    connection.destination.update_columns(health: "down")
    assert_equal :down, connection.wait(burst, retrying: 1)
    connection.pause
    assert_equal :paused, connection.wait(burst, retrying: 1)
  end

  test "a paused connection holds up no other connection to its destination" do
    paused = connect_to(endpoint = start_endpoint)
    Connection.create!(source: sources(:shop), destination: paused.destination, transform: paused.transform)
    paused.pause
    receive 1
    receive 2, from: :shop
    run_due_jobs

    assert_equal [ 2 ], numbers_at(endpoint)
  end

  test "a connection whose flow postie now refuses can be paused" do
    connection = create_connection.tap { it.update_columns(transform: {}) }

    connection.pause
    assert connection.reload.paused?
    connection.resume
    assert_not connection.reload.paused?
  end

  test "what waits goes to the new destination of its connection" do
    freeze_time
    connection = connect_to(start_endpoint { [ 503, {}, [] ] })
    receive 1..3
    run_due_jobs
    assert connection.destination.reload.down?

    endpoint = start_endpoint
    connection.update!(destination: forward(url: endpoint.url))
    run_jobs_for 1.second

    assert_equal [ 1, 2, 3 ], numbers_at(endpoint)
  end

  test "a burst is one of the sizes and times that the editor offers" do
    connection = create_connection
    assert connection.update(bundle_over: "", bundle_within: 900)
    assert connection.update(bundle_over: "5")
    assert_not connection.update(bundle_over: 0)
    assert_not connection.update(bundle_over: 5, bundle_within: 1)
  end

  private
    def connect_to(endpoint)
      Connection.create!(source: sources(:github), destination: forward(url: endpoint.url), transform: Transform.starter("http"))
    end

    def receive(numbers, from: :github)
      Array(numbers).each { sources(from).events.create!(headers: {}, body: it.to_json) }
    end

    def numbers_at(endpoint)
      Array.new(endpoint.requests.size) { JSON.parse(endpoint.requests.pop.body) }
    end

    def made(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"), **)
      Connection.new(source:, destination:, transform:, **).save_once
    end

    def create_connection(source: sources(:github), destination: destinations(:deploys))
      Connection.create!(source:, destination:, transform: sending("Hello"))
    end
end
