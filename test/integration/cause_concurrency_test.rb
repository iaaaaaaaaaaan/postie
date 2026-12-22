require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"
require "test_helpers/queue_test_helper"

class CauseConcurrencyTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include LockTestHelper
  include QueueTestHelper

  self.use_transactional_tests = false

  setup do
    @gate, @answer = Queue.new, 404
    @endpoint = start_endpoint { |request| @heard&.call(request); [ @answer, {}, [ (@gate.pop.to_s if @held) ].compact ] }
    @connection = Connection.create!(source: sources(:github), destination: forward(url: @endpoint.url), transform: Transform.starter("http"))
    perform_enqueued_jobs { 3.times { sources(:github).events.create!(body: "{}", headers: {}) } }
    @endpoint.requests.clear
    @answer = 200
  end

  teardown do
    @gate.close
    Connection.destroy_all
    Cause.delete_all
  end

  test "of two people who press at the same moment, one starts a check" do
    results = 2.times.map { |index| Thread.new { Cause.sole.check(by: User.order(:id).offset(index).first) } }.map(&:value)

    assert_equal [ nil, :checking ], results.sort_by(&:to_s)
    assert_enqueued_jobs 1, only: CauseCheckJob
  end

  test "while a check waits for its answer, nothing sends its event a second time, and nobody waits for it" do
    Cause.sole.check(by: users(:one))
    @held = true
    check = Thread.new { Cause::Check.sole.run }
    @endpoint.requests.pop(timeout: 5)

    first = Delivery.order(:id).first
    assert_equal 2, Delivery.where(id: Delivery.ids).send_again(by: users(:two)), "all but the one that is on its way"
    assert_equal 0, Delivery.where(id: first).dismiss(by: users(:two))

    @gate << "ok"
    assert check.join(5)
    assert_equal "delivered", first.reload.status
    assert_empty @endpoint.requests
  end

  test "of two jobs that find a check at the same moment, one sends its message, and the other nothing" do
    Cause.sole.check(by: users(:one))
    first, second = 2.times.map { Cause::Check.sole }
    @held = true
    sending = Thread.new { first.run }
    @endpoint.requests.pop(timeout: 5)

    assert Thread.new { second.run }.join(5), "the second job waits for no answer"
    assert_empty @endpoint.requests
    @gate << "ok"
    assert sending.join(5)
    assert first.reload.arrived?
  end

  test "postie that stops in the middle of a check sends nothing more by itself" do
    Cause.sole.check(by: users(:one))
    @held = true
    check = Thread.new { Cause::Check.sole.run }
    @endpoint.requests.pop(timeout: 5)
    check.kill.join
    clear_enqueued_jobs

    travel 5.minutes + 1.second
    perform_enqueued_jobs { Delivery.recover }

    assert_equal 3, Delivery.failed.count
    assert_empty @endpoint.requests
    assert_match(/may have arrived/, Cause::Check.sole.error)
    assert_nil Cause.sole.check(by: users(:one)), "a person can press again"
  end

  test "a check pressed while a turn of the line is on its way takes the turn after it" do
    freeze_time
    @connection.destination.update!(most_per_second: "1")
    start, sent = Time.current, []
    @heard = ->(request) do
      sent << [ JSON.parse(request.body)["n"] || "failed", (Time.current - start).round(1) ]
      Cause.sole.check(by: users(:one)) if sent.one?
    end

    3.times { sources(:github).events.create!(body: { n: it + 4 }.to_json, headers: {}) }
    run_jobs_for 10.seconds
    assert_equal [ [ 4, 0 ], [ "failed", 1 ], [ "failed", 2 ], [ "failed", 3 ], [ 5, 4 ], [ 6, 5 ] ], sent, "the check, then the older ones that failed"
  end

  test "a check pressed during a turn to a slow endpoint goes after its answer, and the line after the answer to the check" do
    freeze_time
    @connection.destination.update!(most_per_second: "1")
    answer_in(3.seconds) { Cause.sole.check(by: users(:one)) if @sent.one? }

    3.times { sources(:github).events.create!(body: { n: it + 4 }.to_json, headers: {}) }
    run_jobs_for 30.seconds
    assert_equal [ [ 4, 0 ], [ "failed", 3 ], [ "failed", 6 ], [ "failed", 9 ], [ 5, 12 ], [ 6, 15 ] ], @sent
    assert_equal 1, @most_at_once
  end

  test "what comes while a check waits for a slow endpoint goes after its answer" do
    freeze_time
    @connection.destination.update!(most_per_second: "1")
    answer_in(3.seconds) { sources(:github).events.create!(body: { n: 4 }.to_json, headers: {}) if @sent.one? }

    Cause.sole.check(by: users(:one))
    run_jobs_for 30.seconds
    assert_equal [ [ "failed", 0 ], [ "failed", 3 ], [ "failed", 6 ], [ 4, 9 ] ], @sent
    assert_equal 1, @most_at_once
  end

  test "a check where the destination is down goes now in a turn of its line, and the line keeps its pace after the answer" do
    go_down
    answer_in(0.5.seconds)

    Cause.outage.sole.check(by: users(:one))
    run_jobs_for 10.seconds
    assert_equal [ [ 4, 0 ], [ 5, 1 ], [ 6, 2 ] ], @sent
    assert_equal 1, @most_at_once
  end

  test "a check pressed while the try after a save is on its way goes after its answer, at the pace of the destination" do
    go_down
    answer_in(0.5.seconds) { Cause.outage.sole.check(by: users(:one)) if @sent.one? }

    @connection.destination.update!(url: "#{@endpoint.url}/repaired")
    run_jobs_for 10.seconds
    assert_equal [ [ 4, 0 ], [ 5, 1 ], [ 6, 2 ] ], @sent
    assert_equal 1, @most_at_once
  end

  test "a check pressed during a try that fails again goes a turn after it, and not 5 minutes later" do
    go_down
    @answer = 503
    answer_in(0.5.seconds) { Cause.outage.sole.check(by: users(:one)) if @sent.one? }

    @connection.destination.update!(url: "#{@endpoint.url}/still-down")
    run_jobs_for 10.seconds
    assert_equal [ 4, 1.5 ], @sent.last, "a second after the last request of the try, which sends the oldest and one more"
    assert_equal 1, @most_at_once
    assert_equal "The endpoint answered 503 Service Unavailable. It failed on its side.", Cause::Check.sole.error
  end

  test "two deliveries that fail at the same moment share a cause" do
    Cause.delete_all

    causes = 4.times.map { Thread.new { Delivery.transaction { Cause.behind(:setup, @connection.destination) } } }.map(&:value)
    assert_equal 1, causes.map(&:id).uniq.size
  end

  test "a cause does not end while a delivery fails for it" do
    Delivery.update_all(status: "dismissed")
    failing, done = Queue.new, Queue.new
    fail_one = Thread.new do
      Delivery.transaction do
        Delivery.first.update_columns(status: "failed", cause_id: Cause.behind(:setup, @connection.destination).id)
        failing << true
        done.pop
      end
    end
    failing.pop

    settle = Thread.new { Cause.settle }
    wait_until_blocked 1
    done << true
    [ fail_one, settle ].each(&:join)

    assert_nil Cause.sole.settled_at
  ensure
    done.close
  end

  private
    # Three events that the endpoint of one a second answers with "try again", and it is down. Then it answers.
    def go_down
      freeze_time
      @connection.destination.update!(most_per_second: "1")
      @answer = 503
      3.times { sources(:github).events.create!(body: { n: it + 4 }.to_json, headers: {}) }
      run_jobs_for 10.seconds
      assert @connection.destination.reload.down?
      @answer = 200
    end

    # An endpoint that answers after so long. Meanwhile the other threads of a worker run what is due, and each request
    # that one of them sends counts as at the same time as this one.
    def answer_in(duration, &pressed)
      start, at_once, @sent, @most_at_once = Time.current, 0, [], 0
      @heard = ->(request) do
        @sent << [ JSON.parse(request.body)["n"] || "failed", (Time.current - start).round(1) ]
        @most_at_once = [ @most_at_once, at_once += 1 ].max
        pressed&.call
        travel duration, with_usec: true
        run_due_jobs
        at_once -= 1
      end
    end
end
