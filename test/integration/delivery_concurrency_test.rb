require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"

class DeliveryConcurrencyTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include SlackTestHelper
  include EndpointTestHelper
  include LockTestHelper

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
    first = start_job_without_line
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    receipt = Thread.new { sources(:github).events.create!(headers: {}, body: "{}") }
    assert receipt.join(5), "the webhook waits"
    @gate.close
    first.value
  end

  test "a message that takes too long goes to another job, and of the first one only the try is kept" do
    first = start_job_without_line
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    travel Delivery::Claim::CLAIMED_FOR + 1.second
    second = start_job
    assert @slack.messages.pop(timeout: 5), "nobody takes over"

    @gate << "ok"
    first.value
    assert_equal [ "pending", 1 ], [ @delivery.reload.status, @delivery.attempts.size ]

    @gate << "ok"
    second.value
    assert_equal [ "delivered", 2 ], [ @delivery.reload.status, @delivery.attempts.reload.size ]
  end

  test "two jobs for the same delivery at the same moment send one message" do
    leave_line

    assert_one_message { DeliveryJob.perform_now(@delivery.id) }
  end

  test "two jobs for the same line at the same moment send one message" do
    destination.line_up

    assert_one_message { LineJob.perform_now(destination.id) }
  end

  test "a line that goes on while its last request has no answer yet sends that message once" do
    destination.line_up

    assert_one_message do
      destination.update_columns(next_turn_at: Time.current)
      LineJob.perform_now(destination.id)
    end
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

    4.times.map do |worker|
      Thread.new do
        Timeout.timeout(20) do
          while Delivery.where(event: events).pending.any?
            worker.even? ? LineJob.perform_now(destination.id) : DeliveryJob.perform_now(Delivery.where(event: events).ids.sample)
          end
        end
      end
    end.each(&:value)

    assert_equal [ [ 1, 2, 3, 4, 5, 6 ], 1 ], [ got, most ]
  ensure
    events.each(&:destroy!)
  end

  test "a postie that stops in the middle of a request sends it again once two tries would be over, with the same id, and then no more" do
    endpoint = start_endpoint { [ 200, {}, [ @gate.pop.to_s ] ] }
    @delivery.connection.update!(destination: forward(url: endpoint.url, most_per_second: "10"), transform: Transform.starter("http"))
    destination.line_up

    job = Thread.new { LineJob.perform_now(destination.id) }
    first = endpoint.requests.pop(timeout: 5)
    job.kill.join
    clear_enqueued_jobs
    assert @delivery.reload.pending?

    @gate.close
    travel 1.minute - 1.second
    Delivery.recover
    assert_no_enqueued_jobs
    travel 2.seconds
    perform_enqueued_jobs { Delivery.recover }

    assert @delivery.reload.delivered?
    assert_equal first.headers["webhook-id"], endpoint.requests.pop(true).headers["webhook-id"]
    assert_empty endpoint.requests
  end

  %i[ pause resume ].each do |change|
    test "a webhook that arrives while a person clicks #{change} gets its delivery" do
      connection = @delivery.connection
      connection.pause if change == :resume
      changed = Queue.new

      click = Thread.new do
        Connection.transaction do
          Connection.find(connection.id).public_send(change)
          changed << true
          @gate.pop
        end
      end
      changed.pop

      receipt = Thread.new { sources(:github).events.create!(headers: {}, body: "{}") }

      assert receipt.join(5), "the webhook waits for the click"
      assert_equal [ connection ], receipt.value.deliveries.map(&:connection)
    ensure
      @gate.close
      click.join
    end
  end

  test "a webhook that arrives while a user deletes a connection goes through the other connections" do
    other = connect(sources(:github), "#{@slack.url}/services/alerts")
    deleted = Queue.new

    deletion = Thread.new do
      Connection.transaction do
        @delivery.connection.destroy!
        deleted << true
        @gate.pop
      end
    end
    deleted.pop

    receipt = Thread.new { sources(:github).events.create!(headers: {}, body: "{}") }

    assert receipt.join(5), "the webhook waits for the deletion"
    assert_equal [ other ], receipt.value.deliveries.map(&:connection)
  ensure
    @gate.close
    deletion.join
  end

  test "a message that is on its way while a person moves its connection says where it really went" do
    old, eng = destination, connect(sources(:shop), "#{@slack.url}/services/eng").destination
    old.line_up
    job = Thread.new { LineJob.perform_now(old.id) }
    assert @slack.messages.pop(timeout: 5), "the job sends no message"

    Connection.find(@delivery.connection_id).update!(destination: eng)
    @gate.close
    job.value

    assert_equal [ "delivered", old, eng ], @delivery.reload.then { [ it.status, it.place, it.target ] }
    assert_empty @slack.messages
  end

  test "a job whose connection a person deletes at that moment has nothing to do" do
    waiting = Delivery.method(:waiting)
    Delivery.define_singleton_method(:waiting) { waiting.call.extending { def find_by(...) = super.tap { it&.then { Connection.destroy_all } } } }

    assert_nothing_raised { DeliveryJob.perform_now(@delivery.id) }
    assert_empty @slack.messages
  ensure
    Delivery.define_singleton_method(:waiting, waiting)
  end

  test "an event that expires while its message is on its way goes at once, and the answer changes nothing" do
    old = @delivery.event
    old.update_columns(created_at: 91.days.ago)
    destination.line_up
    job = Thread.new { LineJob.perform_now(destination.id) }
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

    def assert_one_message(&job)
      first = Thread.new(&job)
      assert @slack.messages.pop(timeout: 5), "the first job sends no message"

      second = Thread.new(&job)
      second.join(2)
      @gate.close

      [ first, second ].each(&:value)
      assert_empty @slack.messages
      assert @delivery.reload.delivered?
    end

    # An endpoint takes messages as they come.
    def leave_line
      endpoint = forward(url: "#{@slack.url}/hooks")
      connection = Connection.create!(source: sources(:github), destination: endpoint, transform: Transform.starter("http"))
      @delivery = Delivery.create!(event: events(:push), connection:)
    end

    def start_job_without_line
      leave_line
      start_job
    end

    def start_job
      Thread.new { DeliveryJob.perform_now(@delivery.id) }
    end
end
