require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class CauseTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include DeliveryTestHelper
  include EndpointTestHelper
  include QueueTestHelper

  BROKEN = posting({ path: "body.missing" })

  setup do
    freeze_time
    @answer, @got = 200, []
    @endpoint = start_endpoint do |request|
      @got << JSON.parse(request.body).fetch("n")
      @answer.respond_to?(:call) ? @answer.call(@got.last) : [ @answer, {}, [] ]
    end
    @destination = forward(url: @endpoint.url)
    @connection = connection_to(@destination)
    @user = users(:one)
  end

  test "all that a destination refuses for the same reason share one cause, and another reason has its own" do
    fail_with 401, 1..3
    travel 1.hour
    fail_with 401, 4
    fail_with 404, 5

    assert_equal [ [ "credential", 4, 1.hour.ago ], [ "setup", 1, Time.current ] ],
      @destination.causes.order(:id).map { [ it.reason, it.deliveries.failed.count, it.since ] }
  end

  test "a transform that makes no message is a cause of its connection, and not of the destination" do
    @connection.update!(transform: BROKEN)
    receive 1..2

    cause = Cause.sole
    assert_equal [ "message", @connection, 2 ], [ cause.reason, cause.place, cause.deliveries.count ]
    assert_empty @got
  end

  test "a destination that is down has a cause before anything failed, which ends when it answers again" do
    @answer = 503
    receive 1..4

    assert_equal [ "outage", nil ], Cause.sole.values_at(:reason, :settled_at)
    assert_equal 0, Cause.sole.deliveries.count

    @answer = 200
    run_jobs_for 10.minutes
    assert Cause.sole.settled_at?
  end

  test "an outage ends once nothing waits for its destination, which is still down" do
    @answer = 503
    receive 1..4
    @connection.update!(destination: forward(url: @endpoint.url))

    assert @destination.reload.down?
    assert @destination.causes.sole.settled_at?

    @connection.update!(destination: @destination)
    run_jobs_for 10.minutes
    assert_equal [ "outage", nil ], @destination.causes.order(:id).last.values_at(:reason, :settled_at), "another one, when what goes there finds it down"

    @connection.destroy
    assert_empty Cause.unsettled
  end

  test "an outage opens again at once when what waits comes back to its destination, which is still down" do
    @answer = 503
    receive 1..4
    down_since = @destination.reload.failing_since
    @connection.pause
    Cause.settle
    assert @destination.causes.sole.settled_at?

    @connection.resume
    assert @destination.reload.next_turn_at.future?
    assert_equal [ "outage", down_since ], @destination.causes.unsettled.sole.values_at(:reason, :since), "a resume"

    @connection.update!(destination: forward(url: @endpoint.url))
    assert_empty @destination.causes.unsettled
    @connection.update!(destination: @destination)
    assert_equal [ "outage", down_since ], @destination.causes.unsettled.sole.values_at(:reason, :since), "a move back"
    assert_equal 4, Wire::Problem.all.sole.waiting
  end

  test "what failed because postie gave up stays until a person decides, also when the destination answers again" do
    @answer = 503
    receive 1..4
    travel 3.days + 1.hour
    run_due_jobs
    run_jobs_for 10.minutes
    assert_equal 4, Cause.sole.deliveries.failed.count

    receive 5
    @answer = 200
    run_jobs_for 10.minutes
    assert_equal [ 5 ], numbers_delivered
    assert_nil Cause.sole.settled_at

    check
    assert_equal [ 1, 2, 3, 4, 5 ], numbers_delivered
    assert Cause.sole.settled_at?
  end

  test "one message goes first, and when it arrives the rest goes, oldest first" do
    fail_with 401, 1..4

    @answer = 200
    cause.check(by: @user)
    assert_equal 4, Delivery.failed.count, "nothing changes before the answer"

    DeliveryJob.perform_now(@destination.id)
    assert_equal [ [ 1 ], { "delivered" => 1, "pending" => 3 } ], [ @got, Delivery.group(:status).count ]
    assert_nil Cause.sole.settled_at, "the others are still on their way"

    run_jobs_for 1.second
    assert_equal [ 1, 2, 3, 4 ], @got
    assert_equal [ @user ], Delivery.where.not(id: first_delivery).map(&:resent_by).uniq
    assert Cause.sole.settled_at?
    assert Cause::Check.sole.arrived?
  end

  test "each event that arrived keeps who asked, also the one that went as the check" do
    fail_with 401, 1..3
    @answer = 200
    check

    assert_equal [ @user ] * 3, Delivery.delivered.order(:id).map(&:resent_by)
    assert Delivery.delivered.all?(&:resent_at)
  end

  test "a check that fails sends one message, changes nothing else, and says why" do
    fail_with 401, 1..3
    before = Delivery.order(:id).map { it.attributes.except("updated_at") }

    @answer = 403
    check

    assert_equal [ 1 ], @got
    assert_equal before, Delivery.order(:id).map { it.attributes.except("updated_at") }
    assert_match(/403/, Cause::Check.sole.error)
    assert_nil Cause.sole.settled_at
    assert_equal 2, first_delivery.attempts.count, "the try is kept"
  end

  test "a check that nobody answers says that the message may have arrived" do
    fail_with 401, 1..2

    stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 0.1 }) do
      @answer = ->(_) { sleep 0.5; [ 200, {}, [] ] }
      check
    end

    assert_match(/did not answer in time/, Cause::Check.sole.error)
    assert Delivery.all.all?(&:failed?)
    assert_enqueued_jobs 0
  end

  test "a second press during a check, by whoever, makes no second message" do
    fail_with 401, 1..2
    @answer = 200

    assert_nil cause.check(by: @user)
    assert_equal :checking, cause.check(by: users(:two))
    run_jobs_for 1.second

    assert_equal [ 1, 2 ], @got
  end

  test "a message that is refused for itself does not keep the others from a check" do
    fail_with 401, 1..4
    @answer = ->(number) { [ number <= 2 ? 422 : 200, {}, [] ] }
    check

    assert_equal [ 1, 2, 3, 1, 2, 4 ], @got
    assert_equal [ 3, 4 ], numbers_delivered
    assert Cause::Check.sole.arrived?
    assert Cause.credential.sole.settled_at?
    assert_equal [ "message", @connection, 2 ], [ cause.reason, cause.place, cause.deliveries.failed.count ]
  end

  test "a check keeps the pace of the destination from a message that is refused for itself to the next" do
    fail_with 401, 1..3
    @destination.update!(most_per_second: "1")
    times = []
    @answer = ->(number) { times << (Time.current - @start).round(1); [ number == 3 ? 200 : 422, {}, [] ] }
    @start = Time.current
    cause.check(by: @user)
    run_jobs_for 2.seconds

    assert_equal [ [ 1, 2, 3 ], [ 0, 1, 2 ] ], [ @got, times ]
  end

  test "a check ends with the first answer when each message is refused for itself" do
    fail_with 401, 1..3
    before = Delivery.order(:id).map { it.attributes.except("updated_at") }
    @answer = ->(number) { [ number == 1 ? 413 : 422, {}, [] ] }
    check

    assert_equal [ 1, 2, 3 ], @got
    assert_match(/413/, Cause::Check.sole.error)
    assert_equal before, Delivery.order(:id).map { it.attributes.except("updated_at") }

    stub_const(Cause::Check, :FAULTS, 2) { check }
    assert_equal [ 1, 2 ], @got.drop(3), "the others will have the same"
  end

  test "a check of a destination that is down ends with its answer, whatever that says of the message" do
    fail_with 401, 1..2
    @destination.update_columns(health: "down", failing_since: 1.hour.ago, next_turn_at: 5.minutes.from_now)
    @answer = 422
    assert_nil cause.check(by: @user)
    DeliveryJob.perform_now(@destination.id)

    assert_equal [ 1 ], @got
    assert_not Cause::Check.sole.running?
  end

  test "a check that postie forgets between two messages ends with the answer that it has, once nothing came of it for a while" do
    fail_with 401, 1..2
    @answer = 422
    cause.check(by: @user)
    travel 4.minutes
    DeliveryJob.perform_now(@destination.id)
    clear_enqueued_jobs

    travel 4.minutes
    Cause.recover
    assert Cause::Check.sole.running?
    travel 2.minutes
    Cause.recover
    assert_match(/422/, Cause::Check.sole.error)
  end

  test "a check whose other messages a person lets go of in between ends with the answer that it has" do
    fail_with 401, 1..2
    @answer = 422
    cause.check(by: @user)
    DeliveryJob.perform_now(@destination.id)
    Delivery.where.not(id: first_delivery).dismiss(by: @user)

    run_jobs_for 1.minute
    assert_equal [ 1 ], @got
    assert_match(/422/, Cause::Check.sole.error)
  end

  test "a job that comes twice for a check sends one message" do
    fail_with 401, 1..2
    @answer = 403
    cause.check(by: @user)

    2.times { DeliveryJob.perform_now(@destination.id) }
    assert_equal [ 1 ], @got
  end

  test "a check whose job comes again after postie stopped in the middle of it sends no second message" do
    fail_with 401, 1..2
    cause.check(by: @user)
    Cause::Check.sole.update!(delivery: first_delivery)

    run_jobs_for 1.minute
    assert_empty @got
    assert Cause::Check.sole.running?, "recover ends it, and says that the message may have arrived"
  end

  test "a check that postie forgot ends without another message, and says whether one can be there" do
    fail_with 401, 1..2
    cause.check(by: @user)
    clear_enqueued_jobs

    travel 5.minutes + 1.second
    Cause.recover
    assert_equal "postie did not get to it, so nothing went out.", Cause::Check.last.error

    cause.check(by: @user)
    clear_enqueued_jobs
    Cause::Check.last.update!(delivery: first_delivery)
    travel 5.minutes + 1.second
    Cause.recover
    assert_match(/may have arrived/, Cause::Check.last.error)
    assert_empty @got
  end

  test "an event that the connection skips now leaves, and the next one is the message of the check" do
    @connection.update!(transform: BROKEN)
    receive 1..3

    leave_out_up_to 2
    check

    assert_equal [ 3 ], @got
    assert_equal({ [ "skipped", "Skipped at Only continue if: the event did not match its rules, so postie sent nothing." ] => 2, [ "delivered", nil ] => 1 }, Delivery.group(:status, :skip_reason).count)
    assert Cause.sole.settled_at?
  end

  test "a check goes past a message that another job has" do
    @connection.update!(transform: BROKEN)
    receive 1..3
    leave_out_up_to 1
    Delivery.order(:id).second.claim
    check

    assert_equal [ 3 ], @got
  end

  test "a transform that is still broken sends nothing, and the check has its error" do
    @connection.update!(transform: BROKEN)
    receive 1..3
    check

    assert_empty @got
    assert_equal [ first_delivery, first_delivery.last_error ], Cause::Check.sole.then { [ it.delivery, it.error ] }
    assert_equal 3, Delivery.failed.count
  end

  test "nothing goes to a paused connection, not even a check" do
    fail_with 401, 1..2
    @connection.pause
    @answer = 200

    assert_equal :paused, cause.check(by: @user)
    run_due_jobs
    assert_empty @got
  end

  test "what failed at several connections of a destination goes again, without those that are paused since" do
    other = connection_to(@destination, source: sources(:shop))
    fail_with 401, 1..2
    sources(:shop).events.create!(body: { n: 3 }.to_json, headers: {})
    run_due_jobs
    other.pause
    @got.clear

    @answer = 200
    check
    assert_equal [ 1, 2 ], @got
    assert_nil Cause.sole.settled_at

    other.resume
    run_due_jobs
    assert_equal [ 1, 2, 3 ], @got
    assert Cause.sole.settled_at?
  end

  test "the rest keeps the pace of the destination from when the message of the check really went" do
    fail_with 401, 1..3
    @destination.update!(most_per_second: "1")
    @answer, times = ->(_) { times << Time.current; [ 200, {}, [] ] }, []

    cause.check(by: @user)
    travel 0.9.seconds, with_usec: true # the queue is busy
    run_jobs_for 10.seconds
    assert_equal [ 1, 2, 3 ], @got
    assert times.each_cons(2).all? { |one, next_one| next_one - one >= 1 }, times.inspect
  end

  test "a check takes the next turn of a line that moves" do
    fail_with 401, 1
    @destination.update!(most_per_second: "1")
    @answer, times = ->(_) { times << (Time.current - @start).round(1); [ 200, {}, [] ] }, []
    @start = Time.current
    receive 2..3

    cause.check(by: @user)
    run_jobs_for 10.seconds
    assert_equal [ 2, 1, 3 ], @got
    assert_equal [ 0, 1, 2 ], times
  end

  test "to repair comes before to send again while the next try gets the same answer" do
    [ 401, 404, 422 ].each { fail_with it, 1 }
    causes = Cause.order(:id).to_a
    repair_first = -> { causes.map(&:repair_first?) }
    only_number = posting('{"n":', { path: "body.n" }, "}")
    assert_equal [ [ "credential", @destination ], [ "setup", @destination ], [ "message", @connection ] ], causes.map { [ it.reason, it.editable ] }

    travel 1.minute
    @destination.update!(name: "warehouse")
    @destination.delete_later
    assert Change.last.undo
    @connection.pause
    @connection.resume
    connection_to(@destination, source: sources(:shop)).update!(transform: only_number)
    assert_equal [ true, true, true ], repair_first.call, "none of this repairs anything"

    @destination.update!(url: "#{@endpoint.url}/new")
    assert_equal [ false, false, true ], repair_first.call
    @connection.update!(transform: only_number)
    assert_equal [ false, false, false ], repair_first.call

    travel 1.minute
    @answer = 404
    check causes.second
    assert_equal [ false, true, false ], repair_first.call, "the check got the same answer after the change"
  end

  test "what was down, what moved and what the server had no memory for can arrive with the next try" do
    fail_with 404, 1
    assert Cause.sole.repair_first?
    @connection.update!(destination: forward(url: @endpoint.url))
    assert_equal [ "moved", false, nil ], Cause.unsettled.sole.then { [ it.reason, it.repair_first?, it.editable ] }

    outage = Cause.behind(:outage, @destination)
    assert_equal [ false, @destination ], [ outage.repair_first?, outage.editable ]

    memory = Cause.behind(:message, @connection)
    delivery = @connection.source.events.create!(headers: {}, body: "{}").deliveries.sole
    delivery.update!(status: "failed", last_error: Transform::OUT_OF_MEMORY, cause: memory)
    assert_not memory.repair_first?
    delivery.update!(last_error: nil)
    assert memory.repair_first?
  end

  test "a person who lets go of them ends the cause, but not for what failed since the page was made" do
    fail_with 401, 1..2
    seen = Time.current
    travel 1.minute
    fail_with 401, 3

    assert_equal 2, cause.dismiss(by: @user, failed_until: seen)
    assert_equal [ @user ], Delivery.dismissed.map(&:dismissed_by).uniq
    assert_nil Cause.sole.settled_at

    cause.dismiss(by: @user, failed_until: Time.current)
    assert Cause.sole.settled_at?
  end

  test "what failed at a destination moves with its connection to another one, and goes there after a check" do
    fail_with 401, 1..2
    @answer = 200
    other = forward(url: @endpoint.url)
    @connection.update!(destination: other)

    assert @destination.causes.sole.settled_at?
    cause = Cause.unsettled.sole
    assert_equal [ "moved", @connection, other ], [ cause.reason, cause.place, cause.target ]

    check cause
    assert_equal 2, Delivery.delivered.count
    assert_empty Cause.unsettled
  end

  test "a cause ends when its connection or source is deleted" do
    fail_with 401, 1
    @connection.destroy
    assert_empty Cause.unsettled

    @connection = connection_to(@destination)
    fail_with 401, 2
    assert_equal 1, Cause.unsettled.count
    sources(:github).destroy
    assert_empty Cause.unsettled
  end

  test "a press on a cause leaves alone what a deleted connection failed, so an undo has lost nothing" do
    deleted = connection_to(@destination)
    fail_with 404, 1..2
    deleted.delete_later
    lost = Delivery.where(connection: deleted)
    assert_equal @connection.deliveries.order(:id).to_a, cause.candidates.to_a

    assert_equal 2, cause.dismiss(by: @user, failed_until: Time.current)
    assert_equal [ "failed" ], lost.distinct.pluck(:status)

    @connection.deliveries.update_all(status: :failed)
    Cause.update_all(settled_at: nil)
    @answer = 200
    cause.check(by: @user)
    run_jobs_for 10.seconds
    assert_equal [ 1, 2 ], @got.sort
    assert_equal [ "failed" ], lost.distinct.pluck(:status)
  end

  test "a delivery that waits for a destination that is down is retrying after a check tried it" do
    @answer = 503
    receive 1..4
    waiting = Delivery.order(:id).last
    assert_equal :queued, waiting.state

    Delivery.where.not(id: waiting).delete_all
    travel 1.second
    check
    assert_equal :retrying, waiting.reload.state
  end

  test "a check of a destination that is down sends nothing that waits at a deleted connection" do
    deleted = connection_to(@destination)
    @destination.update_columns(health: "down", failing_since: 1.hour.ago, next_turn_at: 5.minutes.from_now)
    receive 1
    deleted.delete_later

    outage = Cause.behind(:outage, @destination)
    assert_equal @connection.deliveries.to_a, outage.candidates.to_a
    assert_equal @connection.deliveries.to_a, outage.followers.to_a
  end

  private
    def connection_to(destination, source: sources(:github))
      Connection.create!(source:, destination:, transform: Transform.starter("http"))
    end

    def receive(numbers)
      Array(numbers).each { sources(:github).events.create!(body: { n: it }.to_json, headers: {}) }
      run_due_jobs
    end

    def fail_with(answer, numbers)
      @answer = answer
      receive numbers
      @got.clear
    end

    def leave_out_up_to(number)
      rule = { "value" => { "path" => "body.n", "fns" => [] }, "op" => "greater than", "right" => number.to_s }
      filter = { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ rule ] }
      @connection.update!(transform: { "steps" => [ filter, *Transform.starter("http")["steps"] ] })
    end

    def cause = Cause.unsettled.order(:id).first

    def check(cause = self.cause)
      assert_nil cause.check(by: @user)
      run_jobs_for 1.minute
    end

    def first_delivery = Delivery.order(:id).first

    def numbers_delivered
      Delivery.delivered.joins(:event).order(:event_id).pluck("events.body").map { JSON.parse(it)["n"] }
    end
end
