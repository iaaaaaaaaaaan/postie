require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/aws_test_helper"
require "test_helpers/queue_test_helper"

class Delivery::BundleTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include SlackTestHelper
  include AwsTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @start, @answers, @got = Time.current, [], []
    @slack = start_slack do
      @got << [ (Time.current - @start).round, @slack.messages.pop(true)["text"] ]
      @answers.shift || [ 200, {}, [ "ok" ] ]
    end
    @connection = connect(sources(:github), "#{@slack.url}/services/eng", transform: sending("push ", path: "body.n"))
    @connection.update!(bundle_over: 5)
  end

  test "past 5 events within a minute, the rest of that time goes as one message" do
    receive 1..17
    run_jobs_for 2.minutes

    assert_equal [ [ 0, "push 1" ], [ 1, "push 2" ], [ 2, "push 3" ], [ 3, "push 4" ], [ 4, "push 5" ], [ 60, <<~TEXT.chomp ] ], @got
      12 events from github in 1 min:
      • push 6
      • push 7
      • push 8
      • push 9
      • push 10
      • push 11
      • push 12
      • push 13
      • push 14
      • push 15
      …and 2 more
    TEXT
    assert_equal 17, Delivery.delivered.count
    bundle = Delivery.where.not(bundle_at: nil)
    assert_equal [ 12, 1 ], [ bundle.count, bundle.map { it.attempts.sole.request_body }.uniq.size ]
  end

  test "a burst does not load its events again to tell the open pages, since all of them at once can be too large" do
    receive 1..17
    run_jobs_for 30.seconds

    loads = 0
    count = ->(event) { loads += 1 if event.payload[:name] == "Event Load" }
    ActiveSupport::Notifications.subscribed(count, "sql.active_record") { run_jobs_for 1.minute }
    assert_equal 17, Delivery.delivered.count
    assert_operator loads, :<=, 12 + 2, "each once for its line, and the first for the message"
  end

  test "a burst that goes on is one message a minute" do
    12.times do
      receive 1..5
      run_jobs_for 10.seconds
    end
    run_jobs_for 2.minutes

    assert_equal [ 0, 1, 2, 3, 4, 60, 120 ], @got.map(&:first)
    assert_equal 60, Delivery.delivered.count
  end

  # Teams takes 5 cards a minute, so 10 one by one take longer than the minute that a person picked.
  test "a burst for a destination with a slow pace goes as one message once its first events went one by one" do
    times = []
    endpoint = start_endpoint { times << (Time.current - @start) and [ 202, {}, [] ] }
    @connection.update!(destination: Destination::Teams.create!(name: "ops", webhook_url: "#{endpoint.url}/workflows/a"), bundle_over: 10)
    receive 1..40
    run_jobs_for 20.minutes

    assert_equal (0..9).map { it * 12 }, times.first(10).map(&:round)
    assert_equal 11, times.size
    assert_equal 40, Delivery.delivered.count
  end

  test "events that do not come in a burst go one by one" do
    8.times do
      receive 1..1
      run_jobs_for 15.seconds
    end

    assert_equal [ "push 1" ] * 8, @got.map(&:last)
  end

  test "a bundle of one is a message of its own" do
    receive 1..6
    run_jobs_for 2.minutes

    assert_equal [ 60, "push 6" ], @got.last
    assert_nil Delivery.last.bundle_at
  end

  test "an event that the flow does not send is in no bundle" do
    @connection.update!(transform: sending("push ", path: "body.n").tap { it["steps"].unshift("id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.n", "fns" => [] }, "op" => "is not", "right" => "7" } ]) })
    receive 1..8
    run_jobs_for 2.minutes

    assert_equal "2 events from github in 1 min:\n• push 6\n• push 8", @got.last.last
    assert Delivery.skipped.sole.event.body.include?("7")
    assert_equal "Skipped at Only continue if: the event did not match its rules, so postie sent nothing.", Delivery.skipped.sole.skip_reason
  end

  test "a bundle that Slack does not take goes again as it was, and each of its deliveries keeps the try" do
    receive 1..8
    run_jobs_for 30.seconds
    @answers = [ [ 503, {}, [ "busy" ] ] ]
    run_jobs_for 5.minutes

    first, second = @got.last(2)
    assert_equal first.last, second.last
    assert_equal [ 60, 120 ], [ first, second ].map(&:first)
    assert_equal [ [ 503, 200 ] ] * 3, Delivery.where.not(bundle_at: nil).map { it.attempts.map(&:response_code) }
  end

  # A homeserver posts a message once for each transaction ID, and answers a repeat as it answered the first.
  test "an event whose first try got no answer hides nothing of the burst that it goes with later" do
    room = move_to_matrix
    @answers = [ 504 ]
    receive 1..12
    run_jobs_for 5.minutes

    assert_equal (1..12).to_a, orders(room.values).uniq.sort
    assert_equal 12, Delivery.delivered.count
  end

  test "a burst that got no answer goes again under the same ID, so the room gets it once" do
    room = move_to_matrix
    receive 1..5
    run_jobs_for 10.seconds
    receive 6..8
    @answers = [ 504, 504 ]
    run_jobs_for 10.minutes

    assert_equal (1..8).to_a, orders(room.values)
    assert_equal [ 504, 504, 200 ], Delivery.last.attempts.map(&:response_code)
  end

  test "an event that comes after the first try of a burst goes with another one" do
    room = move_to_matrix
    receive 1..8
    run_jobs_for 10.seconds
    @answers = [ 504 ]
    @connection.pause
    @connection.resume
    run_jobs_for 10.seconds
    receive 9..10
    run_jobs_for 5.minutes

    assert_equal (1..10).to_a, orders(room.values)
    assert_equal [ "push 6, push 7, push 8", "push 9, push 10" ], room.values.last(2).map { it.scan(/push \d+/).join(", ") }
  end

  test "each message of a burst that is too large for one has an ID of its own" do
    room = move_to_matrix
    stub_const(Delivery, :BUNDLED, 4) do
      receive 1..15
      run_jobs_for 5.minutes
    end

    assert_equal (1..15).to_a, orders(room.values)
  end

  test "a burst whose one message postie cannot make comes apart, and what is still too much makes a new one" do
    receive 1..17
    made = []
    make = Transform.method(:bundle)
    Transform.define_singleton_method(:bundle) do |lines, *rest, **options|
      made << lines.size
      made.size > 2 ? make.call(lines, *rest, **options) : raise(Transform::Fault, "The transform took longer than 100 ms.")
    end

    run_jobs_past_faults 4.minutes

    assert_equal [ 12, 7, 2 ], made
    assert_equal (1..15).map { "push #{it}" } + [ "2 events from github in 1 min:\n• push 16\n• push 17" ], @got.map(&:last)
    assert_equal 17, Delivery.delivered.count
  ensure
    Transform.define_singleton_method(:bundle, make)
  end

  test "an event that postie itself fails on holds up no other of its burst" do
    receive 1..9
    run_jobs_for 10.seconds
    Delivery.where.not(bundle_at: nil).order(:id).second.event.update_columns(body: "not JSON")

    run_jobs_past_faults 4.minutes

    assert_equal (1..9).to_a - [ 7 ], @got.flat_map { it.last.scan(/push (\d+)/).flatten.map(&:to_i) }
    assert_equal "not JSON", Delivery.pending.sole.event.body
  end

  test "what waited while the connection was paused goes as one message too" do
    @connection.pause
    receive 1..20
    run_due_jobs
    travel 3.hours
    receive 21..30
    @connection.resume
    run_jobs_for 2.minutes

    assert_equal 6, @got.size
    assert_match(/\A25 events from github in 3 h:\n• push 6\n/, @got.last.last)
  end

  test "a bundle that waits when its connection gets another kind of chat goes there, in its syntax and within its limit" do
    receive 1..5
    sources(:github).events.create!(headers: {}, body: { n: "*#{"x" * 1_500}*" }.to_json)
    receive 7..30
    run_jobs_for 10.seconds
    assert_equal 25, Delivery.pending.where.not(bundle_at: nil).count

    endpoint = start_endpoint { [ 200, {}, [ "{}" ] ] }
    @connection.update!(destination: Destination::Discord.create!(name: "eng", webhook_url: "#{endpoint.url}/api/webhooks/1/a"))
    run_jobs_for 2.minutes

    content = JSON.parse(endpoint.requests.pop(true).body)["content"]
    assert_empty endpoint.requests
    assert_operator content.size, :<=, 2_000
    assert_match(/\A25 events from github in 1 min:\n• push \\\*x{293}…\n• push 7\n.*• push 15\n…and 15 more\z/m, content)
    assert_equal 30, Delivery.delivered.count
  end

  # A consumer skips an ID that it had, and so does the queue. A bucket has one object at a key.
  test "a burst whose try got no answer comes apart for a queue and for a bucket, and each event has its own ID there" do
    receive 1..8
    run_jobs_for 10.seconds
    @answers = [ [ 503, {}, [ "no answer" ] ] ]
    run_jobs_for 55.seconds
    waiting = Delivery.pending.ids
    assert_equal 3, waiting.size

    sent = []
    endpoint = start_endpoint do |request|
      sent << (request.method == "PUT" ? [ request.path.split("/").last, request.headers["x-amz-meta-postie-delivery"] ] : JSON.parse(request.body).then { [ it["MessageDeduplicationId"], it.dig("MessageAttributes", "postie-delivery", "StringValue") ] })
      [ 503, {}, [] ]
    end
    @connection.update!(transform: Transform.starter("sqs"), destination: Destination::Sqs.create!(name: "orders", queue_url: "#{endpoint.url}/123456789012/orders.fifo", **ACCESS_KEY))
    run_due_jobs
    assert_includes sent, [ "postie-#{waiting.first}" ] * 2

    @connection.update!(destination: Destination::S3.create!(name: "archive", bucket_url: "#{endpoint.url}/acme-events", **ACCESS_KEY))
    run_due_jobs
    assert_includes sent, [ "#{Delivery.find(waiting.first).event_id}-postie-#{waiting.first}.json", "postie-#{waiting.first}" ]
    assert_equal sent.flatten.map { it[/\d+(?=\.json\z|\z)/].to_i }.uniq - waiting, []
  end

  test "without a bundle, or for a destination that takes none, each event goes by itself" do
    @connection.update!(bundle_over: nil)
    receive 1..8
    run_jobs_for 2.minutes
    assert_equal (1..8).map { "push #{it}" }, @got.map(&:last)

    @connection.update!(bundle_over: 5)
    receive 1..9
    run_jobs_for 10.seconds
    assert_equal 4, Delivery.pending.where.not(bundle_at: nil).count
    endpoint = start_endpoint
    @connection.update!(destination: forward(url: endpoint.url), transform: Transform.starter("http"))
    run_jobs_for 2.minutes
    assert_equal Delivery.last(4).map { "postie-#{it.id}" }, Array.new(endpoint.requests.size) { endpoint.requests.pop.headers["webhook-id"] }
  end

  private
    # A fault fails its job, and the others go on.
    def run_jobs_past_faults(duration)
      over = Time.current + duration
      begin
        run_jobs_for over - Time.current
      rescue Transform::Fault, JSON::ParserError
        retry
      end
    end

    # Returns what the room shows, by transaction ID. It also has the messages that @answers gives no good answer for.
    def move_to_matrix
      room = {}
      homeserver = start_endpoint do |request|
        id = request.path.split("/").last
        room[id] ||= JSON.parse(request.body)["body"]
        [ @answers.shift || 200, {}, [ { event_id: "$#{id}" }.to_json ] ]
      end
      @connection.update!(destination: Destination::Matrix.create!(name: "ops", homeserver: homeserver.url, room_id: "!a:example.org", access_token: "token"))

      room
    end

    def orders(messages)
      messages.flat_map { it.scan(/push (\d+)/).flatten.map(&:to_i) }
    end

    def receive(numbers)
      numbers.each { @connection.source.events.create!(headers: {}, body: { n: it }.to_json) }
    end
end
