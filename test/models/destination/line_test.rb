require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/queue_test_helper"

class Destination::LineTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include SlackTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @start, @answer, @answers, @got = Time.current, 200, {}, []
    @endpoint = start_endpoint do |request|
      number = JSON.parse(request.body).fetch("n")
      @got << [ number, now ]
      code, headers = @answers.fetch(number, @answer)
      [ code, headers || {}, [] ]
    end
    @destination = forward(url: @endpoint.url)
    @connection = Connection.create!(source: sources(:github), destination: @destination, transform: Transform.starter("http"))
  end

  test "an endpoint that is down gets the oldest delivery every 5 minutes, then the rest, oldest first, 10 a second" do
    @answer = 503
    receive 1..6
    run_due_jobs

    assert @destination.reload.down?
    assert_equal [ Time.current, "503 Service Unavailable" ], @destination.values_at(:failing_since, :last_answer)
    assert_equal [ 1, 2, 3 ], numbers, "only the three that show that it is down"

    @got.clear
    run_jobs_for 1.hour
    assert_equal (1..12).map { it * 300 }, @got.filter_map { |number, at| at if number == 1 }
    assert_equal 24, @got.size, "one more delivery goes with the oldest"
    assert_equal 6, Delivery.waiting.count

    receive 7..8
    @answer = 200
    @got.clear
    run_jobs_for 5.minutes + 1.second

    assert_equal [ [ 1, 3900 ], [ 2, 3900.1 ], [ 3, 3900.2 ], [ 4, 3900.3 ], [ 5, 3900.4 ], [ 6, 3900.5 ], [ 7, 3900.6 ], [ 8, 3900.7 ] ], @got
    assert @destination.reload.up?
    assert_equal [ 0, nil, nil, nil ], @destination.values_at(:failures, :failing_since, :last_answer, :next_turn_at)
    assert_equal 8, Delivery.delivered.count
  end

  [ 401, 404, 410, 422 ].each do |status|
    test "answers of #{status}, which a retry cannot change, hold nothing" do
      @answer = status
      receive 1..6
      run_due_jobs

      assert_equal [ 1, 2, 3, 4, 5, 6 ], numbers
      assert_equal 6, Delivery.failed.count
      assert @destination.reload.up?
    end
  end

  test "an answer that a retry cannot change does not end a hold, or everything that waits would fail too" do
    @answer = 503
    receive 1..6
    run_due_jobs
    assert @destination.reload.down?

    @answer = 404
    run_jobs_for 5.minutes
    assert @destination.reload.down?
    assert_equal "404 Not Found", @destination.last_answer
    assert_equal [ 2, 4 ], [ Delivery.failed.count, Delivery.waiting.count ], "only the two that show it"

    @answer = 200
    run_jobs_for 6.minutes
    assert @destination.reload.up?
    assert_equal 4, Delivery.delivered.count
  end

  test "an event that the endpoint refuses holds up no other when the endpoint is back" do
    @answer = 503
    receive 1..4
    run_due_jobs

    @answer, @answers = 200, { 1 => 422 }
    run_jobs_for 5.minutes + 1.second

    assert @destination.reload.up?
    assert_equal [ 1, 3 ], [ Delivery.failed.count, Delivery.delivered.count ]
  end

  test "an answer in between starts the count again" do
    @answers = { 1 => 503, 2 => 503, 4 => 503, 5 => 503 }
    receive 1..6
    run_due_jobs

    assert @destination.reload.up?
    assert_equal [ 3, 6 ], Delivery.delivered.map { number_of(it) }.sort
  end

  test "one event that the endpoint always stumbles over holds up no other, for 3 days" do
    @answers = { 1 => 500 }
    receive 1..1
    run_jobs_for 5.hours
    assert @destination.reload.up?
    assert_operator @got.size, :>, Attempt::KEPT

    receive 2..2
    run_due_jobs
    assert Delivery.delivered.exists?(event: event(2))

    travel_to event(1).created_at + 3.days + 1.hour
    run_due_jobs
    assert_equal [ "failed", "postie gave up after 3 days." ], event(1).deliveries.sole.values_at(:status, :last_error)
  end

  test "two events that the endpoint always stumbles over hold up others only for a few tries" do
    @answers = { 1 => 500, 2 => 500 }
    receive 1..2
    run_jobs_for 1.minute
    assert @destination.reload.down?

    receive 3..4
    run_jobs_for 10.minutes
    assert_equal [ 3, 4 ], Delivery.delivered.map { number_of(it) }.sort
  end

  test "tries from before a move to this destination say nothing about it" do
    @answers = { 1 => 500 }
    receive 1..1
    run_jobs_for 90.seconds
    broken = start_endpoint { [ 503, {}, [] ] }
    other = Connection.create!(source: sources(:shop), destination: forward(url: broken.url), transform: Transform.starter("http"))
    3.times { other.source.events.create!(headers: {}, body: { n: 2 + it }.to_json) }
    run_jobs_for 30.seconds - 1
    assert_equal 3, broken.requests.size

    travel 1.second
    other.update!(destination: @destination)
    run_due_jobs

    assert_equal [ 1, 1, 1, 2, 3, 4 ], numbers
    assert @destination.reload.up?
    assert_equal 3, other.deliveries.delivered.count
  end

  test "a burst in one message that a chat always stumbles over counts as one" do
    got = []
    slack = start_endpoint do |request|
      got << JSON.parse(request.body)["text"]
      [ got.last.include?("events from") ? 500 : 200, {}, [] ]
    end
    @connection.update!(destination: Destination::Slack.create!(name: "deploys", webhook_url: "#{slack.url}/services/a"), transform: sending("push ", path: "body.n"), bundle_over: 3)
    receive 1..8
    run_jobs_for 5.minutes

    assert_operator got.count { it.include?("5 events from") }, :>=, 3
    assert @connection.reload.destination.up?
  end

  test "an event that makes no request does not cost a try" do
    @connection.update!(transform: Transform.starter("http").tap { it["steps"].unshift("id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.n", "fns" => [] }, "op" => "is not", "right" => "1" } ]) })
    receive 1..4
    @destination.update_columns(health: "down", next_turn_at: Time.current)
    LineJob.perform_now(@destination.id)

    assert_equal [ 2, 3, 4 ], numbers
    assert Delivery.skipped.exists?(event: event(1))
  end

  test "postie gives up on what it holds after 3 days, and goes on with what is newer" do
    @answer = 503
    receive 1..3
    run_due_jobs
    travel 1.day
    receive 4..4
    travel 2.days + 1.second
    run_due_jobs

    assert_equal [ [ "postie gave up after 3 days." ] * 3, 1 ], [ Delivery.failed.map(&:last_error), Delivery.waiting.count ]

    @answer = 200
    run_jobs_for 5.minutes
    assert Delivery.delivered.exists?(event: event(4))
  end

  test "a 429 with a wait stops the whole destination for as long, and starts no hold" do
    @answers = { 2 => [ 429, { "retry-after" => "30" } ] }
    receive 1..4
    run_due_jobs
    @answers.clear

    assert @destination.reload.throttled?
    assert_equal [ 1, 2 ], numbers
    assert_equal @start + 30.seconds, @destination.next_turn_at

    run_jobs_for 29.seconds
    assert_equal [ 1, 2 ], numbers

    run_jobs_for 2.seconds
    assert_equal [ [ 2, 30 ], [ 3, 30.1 ], [ 4, 30.2 ] ], @got.drop(2)
    assert @destination.reload.up?
  end

  test "an answer to a request from before a 429 does not cut its wait short" do
    @answers = { 1 => [ 429, { "retry-after" => "30" } ] }
    receive 1..1
    run_due_jobs

    @destination.hear(Delivery.last, Destination::Delivered.new(exchange: nil), Time.current)
    @destination.hear(Delivery.last, Destination::Retry.new(exchange: nil, wait: 5.seconds), Time.current)

    assert @destination.reload.throttled?
    assert_equal @start + 30.seconds, @destination.next_turn_at
  end

  test "a 429 with a wait from an endpoint that was down ends the hold" do
    @answer = 503
    receive 1..3
    run_due_jobs

    @answer = [ 429, { "retry-after" => "20" } ]
    run_jobs_for 5.minutes
    assert @destination.reload.throttled?

    @answer = 200
    run_jobs_for 21.seconds
    assert_equal 3, Delivery.delivered.count
  end

  test "an endpoint gets no more requests a second than a person allows, one at a time and oldest first" do
    @destination.update!(most_per_second: "4")
    receive 1..5
    run_jobs_for 10.seconds
    receive 6..6
    run_jobs_for 10.seconds

    assert_equal [ 0, 0.25, 0.5, 0.75, 1, 10 ], @got.map(&:last)
  end

  {
    Destination::Slack => [ { webhook_url: "/services/a" }, [ 0, 1, 2 ] ],
    Destination::GoogleChat => [ { webhook_url: "/v1/spaces/a/messages?key=b&token=c" }, [ 0, 1, 2 ] ],
    Destination::Teams => [ { webhook_url: "/workflows/a" }, [ 0, 12, 24 ] ]
  }.each do |kind, (setup, expected)|
    test "#{kind.title} gets messages at the pace that it documents" do
      assert_equal expected, times_of_three_to(kind) { |url| setup.transform_values { "#{url}#{it}" } }
    end
  end

  { "42" => [ 0, 1, 2 ], "-1001234567890" => [ 0, 3, 6 ], "@deploys" => [ 0, 3, 6 ] }.each do |chat_id, expected|
    test "Telegram gets messages at the pace that it documents for the chat #{chat_id}" do
      stub_const(Destination::Telegram, :API, "#{start_endpoint { @got << [ nil, now ] and [ 200, {}, [ "{}" ] ] }.url}") do
        assert_equal expected, times_of_three_to(Destination::Telegram) { { bot_token: "123456789:#{"a" * 35}", chat_id: } }
      end
    end
  end

  test "a kind whose platform names no pace, or one far above this, has none of its own" do
    paced = [ Destination::Slack, Destination::Teams, Destination::GoogleChat, Destination::Telegram, Destination::GithubIssues ]

    assert_equal paced, Destination.kinds.select { it.new(config: { chat_id: "42" }).rate }
  end

  test "a line of one a second holds no thread while it waits for its next turn, however many events come in" do
    @destination.update!(most_per_second: "1")
    receive 1..10
    run_due_jobs
    receive 11..20
    run_due_jobs

    assert_equal [ 1, 1 ], [ numbers.size, line_jobs.size ]
    run_jobs_for 1.minute
    assert_equal (1..20).to_a, numbers
    assert_equal 0.1, @waits.max.round(3)
  end

  # The worker looks for jobs once a second, so a job for each turn would take most of the pace of a quicker line. A job
  # stays for a second, and may take one more turn at its end.
  { "1" => [ 0 ], "2" => [ 0, 0.5, 1 ], "5" => [ 0, 0.2, 0.4, 0.6, 0.8, 1 ] }.each do |rate, times|
    test "a line of #{rate} a second takes the turns that come within half a second, for about a second" do
      @destination.update!(most_per_second: rate)
      receive 1..10
      clear_enqueued_jobs
      @destination.line_up

      LineJob.perform_now(@destination.id)

      taken = @got.map(&:last)
      assert_equal times, taken.first(times.size)
      assert_operator taken.size, :<=, times.size + (times.one? ? 0 : 1)
    end
  end

  test "a line with quick turns leaves its thread to others after a second" do
    @destination.update_columns(health: "catching_up")
    receive 1..30
    @destination.line_up
    assert_changes -> { numbers.size }, from: 0, to: 11 do
      LineJob.perform_now(@destination.id)
    end

    run_jobs_for 5.seconds
    assert_equal (1..30).map { [ it, (0.1 * (it - 1)).round(1) ] }, @got
  end

  test "a line in a queue that is late keeps to one job, which holds no thread" do
    @destination.update!(most_per_second: "1")
    receive 1..2
    run_due_jobs

    3.times do |index|
      travel 6.seconds
      receive (3 + index)..(3 + index)
      perform_enqueued_jobs only: DeliveryJob
    end
    assert_operator line_jobs.size, :>, 1
    run_due_jobs

    assert_equal [ 1, 1 ], [ @got.count { |_, at| at >= 18 }, line_jobs.size ]
    assert_equal 0, @waits.max
    run_jobs_for 5.seconds
    assert_equal [ [ 1, 0 ], [ 2, 18 ], [ 3, 19 ], [ 4, 20 ], [ 5, 21 ] ], @got
  end

  test "a line in a queue that is far behind gets no job for each event that comes meanwhile" do
    @destination.update!(most_per_second: "1")
    receive 1..1
    run_due_jobs
    travel 0.5.seconds
    receive 2..9

    travel 30.seconds
    perform_enqueued_jobs only: DeliveryJob

    assert_equal 1, line_jobs.size
    run_jobs_for 10.seconds
    assert_equal (1..9).to_a, numbers
  end

  test "the next event goes on with a line whose job was lost" do
    @destination.update!(most_per_second: "1")
    receive 1..3
    run_due_jobs
    clear_enqueued_jobs

    travel 10.seconds
    receive 4..4
    run_jobs_for 5.seconds
    assert_equal [ [ 1, 0 ], [ 2, 10 ], [ 3, 11 ], [ 4, 12 ] ], @got
  end

  test "a change of its setup tries a destination at once" do
    @answer = 503
    receive 1..3
    run_due_jobs
    assert @destination.reload.down?

    @answer = 200
    @destination.update!(name: "Billing API")
    run_due_jobs
    assert @destination.reload.down?

    @destination.update!(sign_in: "bearer", token: "a-new-token")
    run_due_jobs
    assert_equal 3, Delivery.delivered.count
  end

  test "a destination that is down, with nothing that waits, gets the next event at once" do
    @answer = 503
    receive 1..3
    run_due_jobs
    Delivery.destroy_all
    run_jobs_for 10.minutes
    assert_equal [ "down", nil ], @destination.reload.values_at(:health, :next_turn_at)

    @answer = 200
    receive 4..4
    run_due_jobs
    assert @destination.reload.up?
    assert Delivery.sole.delivered?
  end

  test "recovery goes on with a line whose job was lost, and gives no job to a delivery in it" do
    @answer = 503
    receive 1..6
    run_due_jobs
    clear_enqueued_jobs

    travel 4.minutes
    Delivery.recover
    assert_empty enqueued_jobs

    travel 2.minutes
    Delivery.recover
    assert_equal [ [ "LineJob", [ @destination.id ] ] ], enqueued_jobs.map { [ it["job_class"], it[:args] ] }

    @answer = 200
    run_due_jobs
    assert_equal 6, Delivery.delivered.count
  end

  test "a delivery that postie itself fails on does not stop the line" do
    receive 1..3
    @destination.update_columns(health: "catching_up", next_turn_at: Time.current)
    Event.where(id: event(1)).update_all(body: "not JSON")

    assert_raises(JSON::ParserError) { LineJob.perform_now(@destination.id) }
    run_due_jobs

    assert_equal [ 2, 3 ], numbers
    assert_equal 1.minute, Delivery.waiting.sole.next_attempt_at - Delivery.waiting.sole.created_at
  end

  test "a delivery that postie itself fails on neither keeps a destination down nor is tried in a loop" do
    receive 1..3
    @destination.update_columns(health: "down", next_turn_at: Time.current)
    Event.where(id: event(1)).update_all(body: "not JSON")
    clear_enqueued_jobs

    @answer = 503
    assert_raises(JSON::ParserError) { LineJob.perform_now(@destination.id) }
    assert_equal [ 2 ], numbers
    assert_equal [ 5.minutes.from_now, 1 ], [ @destination.reload.next_turn_at, line_jobs.size ]

    Event.where(id: [ event(2), event(3) ]).update_all(body: "not JSON")
    travel 5.minutes
    clear_enqueued_jobs
    assert_raises(JSON::ParserError) { LineJob.perform_now(@destination.id) }
    assert_equal [ 5.minutes.from_now, 1 ], [ @destination.reload.next_turn_at, line_jobs.size ]

    @answer = 200
    receive 4..5
    travel 5.minutes
    4.times { assert_raises(JSON::ParserError) { run_due_jobs } } # the try that 4 gets through in, then 1, 2 and 3 once each
    run_due_jobs
    assert_equal [ 2, 4, 5 ], numbers
    assert @destination.reload.up?
  end

  private
    # When each of three messages arrives that come in at once.
    def times_of_three_to(kind)
      endpoint = start_endpoint { @got << [ nil, now ] and [ 200, {}, [ "{}" ] ] }
      @connection.update!(destination: kind.create!(name: "ops", **yield(endpoint.url)), transform: sending("Hello"))
      receive 1..3
      run_jobs_for 1.minute

      assert_equal 3, Delivery.delivered.count
      @got.map(&:last)
    end

    def receive(numbers)
      numbers.each { @connection.source.events.create!(headers: {}, body: { n: it }.to_json) }
    end

    def line_jobs = enqueued_jobs.select { it["job_class"] == "LineJob" }
    def now = (Time.current - @start).round(3)
    def numbers = @got.map(&:first)
    def number_of(delivery) = delivery.event.payload["n"]
    def event(number) = Event.find_by!(body: { n: number }.to_json)
end
