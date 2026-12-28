require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/queue_test_helper"

class Destination::LineTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include SlackTestHelper
  include QueueTestHelper

  FAULTY = { headers: [], body: "1" } # an event that raises an error inside postie when it is delivered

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
    run_jobs_for 10.minutes + 1.second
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
    run_jobs_for 1.second

    assert_equal [ 1, 1, 1, 2, 3, 4 ], numbers
    assert @destination.reload.up?
    assert_equal 3, other.deliveries.delivered.count
  end

  test "an event that makes no request does not cost a try" do
    leave_out 1
    receive 1..4
    @destination.update_columns(health: "down", next_turn_at: Time.current)
    run_jobs_for 1.second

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
    @got.clear
    run_due_jobs

    assert_equal [ [ "postie gave up after 3 days." ] * 3, 1 ], [ Delivery.failed.map(&:last_error), Delivery.waiting.count ]
    assert_equal [ 1, 4 ], numbers, "the try of the oldest stands for the others that waited too long"
    assert_equal [ [ "outage", 3 ] ], Cause.unsettled.map { |cause| [ cause.reason, cause.deliveries.failed.count ] }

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
    @destination.hear(Delivery.last, Destination::Retry.new(exchange: nil), Time.current)

    assert @destination.reload.throttled?
    assert_equal [ 0, @start + 30.seconds ], @destination.values_at(:failures, :next_turn_at)
  end

  test "an event that the flow leaves out does not cut a wait short that began meanwhile" do
    leave_out 1
    receive 1..2
    left_out, other = Delivery.order(:id).to_a
    ask_to_wait = ->(*, loaded) do
      wait = Destination::Retry.new(exchange: nil, wait: 30.seconds)
      @destination.hear(other, wait, Time.current) if loaded[:class_name] == "Event"
    end
    ActiveSupport::Notifications.subscribed(ask_to_wait, "instantiation.active_record") { @destination.take_turn }

    assert left_out.reload.skipped?
    assert_equal [ "throttled", @start + 30.seconds ], @destination.reload.values_at(:health, :next_turn_at)
  end

  test "a change of its setup ends a wait" do
    @answers = { 1 => [ 429, { "retry-after" => "3600" } ] }
    receive 1..2
    run_due_jobs
    assert @destination.reload.throttled?

    @answers.clear
    @destination.update!(url: "#{@endpoint.url}/another")
    run_jobs_for 1.second
    assert_equal [ 2 ], Delivery.delivered.map { number_of(it) }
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

  test "Slack has the pace that it documents, and the others have none of their own" do
    assert_equal({ "Slack" => 1 }, Destination::KINDS.index_with { Destination.const_get(it).new.rate }.compact)
  end

  test "two slow destinations leave a thread to the others" do
    worker = Rails.application.config_for(:queue).fetch(:workers).sole

    assert_operator worker.fetch(:threads), :>, 2 * Destination::PLACES
  end

  test "a turn never reads all deliveries that a connection ever had" do
    receive 1..2
    statements = []
    collect = ->(*, query) { statements << query[:sql] if query[:sql].match?(/\ASELECT .* FROM "deliveries"/) }
    ActiveSupport::Notifications.subscribed(collect, "sql.active_record") { @destination.take_turn }
    plans = statements.flat_map { |sql| Delivery.lease_connection.select_rows("EXPLAIN QUERY PLAN #{sql}").map(&:last) }

    assert_not_empty plans.grep(/SEARCH deliveries/)
    assert_empty plans.grep(/SCAN deliveries|SEARCH deliveries .*\(connection_id=\?\)/)
  end

  test "a line of one a second keeps its pace and one job, however many events come in" do
    @destination.update!(most_per_second: "1")
    receive 1..10
    run_due_jobs
    receive 11..20
    run_due_jobs

    assert_equal [ 1, 1 ], [ numbers.size, enqueued_jobs.size ]
    run_jobs_for 1.minute
    assert_equal (1..20).map { [ it, it - 1 ] }, @got
    assert_no_enqueued_jobs
  end

  test "a job too many finds that it is not its turn" do
    @destination.update!(most_per_second: "1")
    receive 1..3
    5.times { @destination.deliver_later }
    run_jobs_for 0.5.seconds
    5.times { @destination.deliver_later }
    run_jobs_for 5.seconds

    assert_equal [ [ 1, 0 ], [ 2, 1 ], [ 3, 2 ] ], @got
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
    run_jobs_for 1.second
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
    assert Delivery.sole.delivered?
    run_jobs_for 1.second
    assert @destination.reload.up?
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
    assert_equal [ [ @destination.id ] ], enqueued_jobs.map { it[:args] }

    @answer = 200
    run_jobs_for 1.second
    assert_equal 6, Delivery.delivered.count
  end

  test "a delivery that postie itself fails on does not stop the line" do
    receive 1..3
    @destination.update_columns(health: "catching_up", next_turn_at: Time.current)
    Event.where(id: event(1)).update_all(FAULTY)

    assert_raises(NoMethodError) { run_due_jobs }
    run_jobs_for 1.second

    assert_equal [ 2, 3 ], numbers
    assert_equal 1.minute, Delivery.waiting.sole.next_attempt_at - Delivery.waiting.sole.created_at
  end

  test "a delivery that postie itself fails on neither keeps a destination down nor is tried in a loop" do
    receive 1..3
    @destination.update_columns(health: "down", next_turn_at: Time.current)
    Event.where(id: event(1)).update_all(FAULTY)
    clear_enqueued_jobs

    @answer = 503
    assert_raises(NoMethodError) { DeliveryJob.perform_now(@destination.id) }
    assert_equal [ 2 ], numbers
    assert_equal 5.minutes.from_now, @destination.reload.next_turn_at

    Event.where(id: [ event(2), event(3) ]).update_all(FAULTY)
    travel 5.minutes
    clear_enqueued_jobs
    assert_raises(NoMethodError) { DeliveryJob.perform_now(@destination.id) }
    assert_equal 5.minutes.from_now, @destination.reload.next_turn_at

    @answer = 200
    receive 4..5
    faults = 0
    begin
      run_jobs_for 20.minutes
    rescue NoMethodError
      faults += 1
      retry if faults < 50
    end
    assert_equal [ 2, 4, 5 ], numbers
    assert_operator faults, :<, 20
    assert @destination.reload.up?
  end

  test "postie gives up on a message that it fails on itself, 3 days after it came" do
    receive 1..1
    delivery = event(1).deliveries.sole
    Event.where(id: event(1)).update_all(FAULTY)
    travel 3.days - 1.second
    assert_raises(NoMethodError) { DeliveryJob.perform_now(@destination.id) }
    assert_predicate delivery.reload, :pending?

    travel 31.minutes
    assert_raises(NoMethodError) { DeliveryJob.perform_now(@destination.id) }
    assert_equal [ "failed", "postie gave up after 3 days." ], delivery.reload.values_at(:status, :last_error)
  end

  test "a late message that arrived before postie failed is not one that postie gave up on" do
    receive 1..1
    clear_enqueued_jobs
    travel 4.days
    delivery = event(1).deliveries.sole
    delivery.target.define_singleton_method(:hear) { |*| raise ActiveRecord::StatementTimeout, "database is locked" }
    assert_raises(ActiveRecord::StatementTimeout) { delivery.claim.deliver }

    assert_equal [ 1 ], numbers
    assert_equal "delivered", delivery.reload.status
    assert_empty Cause.all
  end

  private
    def leave_out(number)
      rule = { "value" => { "path" => "body.n", "fns" => [] }, "op" => "is not", "right" => number.to_s }
      filter = { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ rule ] }
      @connection.update!(transform: { "steps" => [ filter, *Transform.starter("http")["steps"] ] })
    end

    def receive(numbers)
      numbers.each { @connection.source.events.create!(headers: {}, body: { n: it }.to_json) }
    end

    def now = (Time.current - @start).round(3)
    def numbers = @got.map(&:first)
    def number_of(delivery) = delivery.event.payload["n"]
    def event(number) = Event.find_by!(body: { n: number }.to_json)
end
