require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"
require "test_helpers/queue_test_helper"

class DeliveryConcurrencyTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include SlackTestHelper
  include EndpointTestHelper
  include LockTestHelper
  include QueueTestHelper

  self.use_transactional_tests = false

  setup do
    @gate = Queue.new
    @slack = start_slack { [ 200, {}, [ @gate.pop.to_s ] ] }
    @delivery = Delivery.create!(event: events(:push), connection: connect(sources(:github), "#{@slack.url}/services/deploys"))
  end

  teardown do
    @gate.close
    Connection.destroy_all
  end

  test "a webhook does not wait for a message that is on its way" do
    first = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    receipt = Thread.new { sources(:github).events.create!(headers: {}, body: "{}") }
    assert receipt.join(5), "the webhook waits"
    @gate.close
    first.value
  end

  test "a message that takes too long goes to another job, and of the first one only the try is kept" do
    first = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    travel Delivery::CLAIMED_FOR + 1.second
    second = start_job
    assert @slack.messages.pop(timeout: 5), "nobody takes over"

    @gate << "ok"
    first.value
    assert_equal [ "pending", 1 ], [ @delivery.reload.status, @delivery.attempts.size ]

    @gate << "ok"
    second.value
    assert_equal [ "delivered", 2 ], [ @delivery.reload.status, @delivery.attempts.reload.size ]
  end

  test "a message that is on its way when somebody sets the clock a minute ahead goes to no other job" do
    first = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    travel Transform::Engine::DEADLINE.seconds + Deadline::LIMIT + 1.minute
    assert start_job.join(5), "the second job waits"
    assert_empty @slack.messages

    @gate.close
    first.value
    assert_equal [ "delivered", 1 ], [ @delivery.reload.status, @delivery.attempts.size ]
  end

  test "two jobs at the same moment send one message" do
    first, second = Array.new(2) { start_job }
    assert @slack.messages.pop(timeout: 5), "no job sends a message"

    Timeout.timeout(5) { sleep 0.01 while [ first, second ].all?(&:alive?) }
    assert_empty @slack.messages

    @gate.close
    [ first, second ].each(&:value)
    assert @delivery.reload.delivered?
  end

  test "a line sends nothing while its last request has no answer, though its next turn has come" do
    2.times { sources(:github).events.create!(headers: {}, body: "{}") }
    first = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    travel 5.seconds
    assert start_job.join(5), "the second job waits"
    assert_empty @slack.messages

    @gate.close
    first.value
  end

  test "a destination without a line gets two messages at once, and no thread waits for a third" do
    leave_line
    3.times { sources(:github).events.create!(headers: {}, body: "{}") }
    jobs = Array.new(2) { start_job }
    2.times { assert @slack.messages.pop(timeout: 5), "a job sends no message" }

    assert start_job.join(5), "the third job waits"
    assert_empty @slack.messages

    @gate << "ok"
    Timeout.timeout(5) { sleep 0.01 while jobs.all?(&:alive?) }
    third = start_job
    assert @slack.messages.pop(timeout: 5), "the free place stays free"

    @gate.close
    [ *jobs, third ].each(&:value)
  end

  test "with several workers, a line sends one message at a time, in the order in which the events came" do
    under_way, most, got = 0, 0, []
    lock = Mutex.new
    endpoint = start_endpoint do |request|
      lock.synchronize { most = [ most, under_way += 1 ].max }
      sleep 0.02
      lock.synchronize { under_way -= 1 and got << JSON.parse(request.body)["n"] }
      [ 200, {}, [ "ok" ] ]
    end
    @delivery.connection.update!(destination: forward(url: endpoint.url, most_per_second: "50"), transform: Transform.starter("http"))
    Delivery.delete_all
    events = (1..6).map { |n| sources(:github).events.create!(headers: {}, body: { n: }.to_json) }
    destination.line_up

    4.times.map do
      Thread.new do
        Timeout.timeout(20) do
          while Delivery.where(event: events).pending.any?
            DeliveryJob.perform_now(destination.id)
            sleep 0.01
          end
        end
      end
    end.each(&:value)

    assert_equal [ [ 1, 2, 3, 4, 5, 6 ], 1 ], [ got, most ]
  ensure
    events.each(&:destroy!)
  end

  test "a postie that is killed in the middle of a request sends it again within minutes, with the same ID, and what waited behind it" do
    endpoint = start_endpoint { |request| [ 200, {}, [ (@gate.pop.to_s if request.body == '{"n":1}').to_s ] ] }
    @delivery.connection.update!(destination: forward(url: endpoint.url, most_per_second: "10"), transform: Transform.starter("http"))
    Delivery.delete_all
    events = (1..3).map { |n| sources(:github).events.create!(headers: {}, body: { n: }.to_json) }
    killed = fork { DeliveryJob.perform_now(destination.id) }
    first = endpoint.requests.pop(timeout: 5)
    Process.kill :KILL, killed
    Process.wait killed
    clear_enqueued_jobs

    @gate.close
    perform_enqueued_jobs { Delivery.recover }
    assert_empty endpoint.requests, "its claim is not over"
    travel Delivery::CLAIMED_FOR + 1.second
    Delivery.recover
    run_jobs_for 1.second

    again, *others = Array.new(3) { endpoint.requests.pop(timeout: 1) }
    assert_equal first.headers["webhook-id"], again.headers["webhook-id"]
    assert_equal [ '{"n":1}', '{"n":2}', '{"n":3}' ], [ again, *others ].map(&:body)
    assert_empty endpoint.requests
  ensure
    events.each(&:destroy!)
  end

  test "a message that is on its way while a person moves its connection says where it really went" do
    old, eng = destination, connect(sources(:shop), "#{@slack.url}/services/eng").destination
    job = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    Connection.find(@delivery.connection_id).update!(destination: eng)
    @gate.close
    job.value

    assert_equal [ "delivered", old, eng ], @delivery.reload.then { [ it.status, it.place, it.target ] }
    assert_empty @slack.messages
  end

  test "an event that expires while its message is on its way goes at once, and the answer changes nothing" do
    old = @delivery.event
    old.update_columns(created_at: 31.days.ago)
    job = start_job
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    Event.expire
    assert_not Event.exists?(old.id)

    @gate.close
    assert_nothing_raised { job.value }
    assert_empty Attempt.where(delivery_id: @delivery.id)
    assert_empty @slack.messages
  end

  private
    def destination = @delivery.connection.destination

    # An endpoint takes messages as they come.
    def leave_line
      endpoint = forward(url: "#{@slack.url}/hooks")
      connection = Connection.create!(source: sources(:github), destination: endpoint, transform: Transform.starter("http"))
      @delivery = Delivery.create!(event: events(:push), connection:)
    end

    def start_job
      id = destination.id
      Thread.new { DeliveryJob.perform_now(id) }
    end
end
