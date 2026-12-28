require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/worker_test_helper"

class Wire::StandstillTest < ActiveSupport::TestCase
  include DeliveryTestHelper, WorkerTestHelper

  setup do
    create_queue_tables
    freeze_time
    @connection = connect(sources(:github))
    @delivery = receive_event(sources(:github), { @connection => :queued }).deliveries.sole
    @delivery.update_columns(next_attempt_at: Time.current)
  end

  test "nothing goes out while no job runs, from a minute after something was due" do
    2.times { receive_event(sources(:github), { @connection => :queued }) }
    due_at = Time.current
    travel 1.minute
    assert_nil standstill

    travel 1.second
    assert_equal [ 3, due_at ], [ standstill.waiting, standstill.since ]

    start_worker
    assert_nil standstill
  end

  test "nothing goes out although a job seems to run, once something was due for 10 minutes" do
    receive_event(sources(:shop), { connect(sources(:shop), "before") => :delivered }, at: 1.day.ago)
    travel 10.minutes
    start_worker
    assert_nil standstill

    travel 1.second
    assert_equal 1, standstill.waiting

    @delivery.claim
    assert_nil standstill, "it is on its way"
    @delivery.update_columns(claimed_until: nil)

    other = receive_event(sources(:shop), { connect(sources(:shop), "after") => :delivered }, at: 9.minutes.ago)
    assert_nil standstill, "another message went out"
    other.deliveries.sole.attempts.sole.update!(sent_at: 10.minutes.ago)
    assert_not_nil standstill
  end

  test "postie does not stand still for what has to wait" do
    travel 1.hour
    @connection.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)
    assert_nil standstill
    @connection.destination.update_columns(next_turn_at: Time.current)
    assert_equal 1, standstill.waiting, "the wait is over"

    @connection.pause
    assert_nil standstill
  end

  test "a message that a check would send waits too" do
    @delivery.update!(status: :failed)
    fail_as_postie_does(@delivery)
    travel 1.hour
    assert_nil standstill

    check = Cause.sole.checks.create!(user: users(:one))
    travel 2.minutes
    assert_equal [ 1, check.created_at ], [ standstill.waiting, standstill.since ]
    assert_nil Wire::Standstill.of(Project.create!(name: "Other"))

    check.update!(delivery: @delivery)
    assert_nil standstill, "it went out"
  end

  test "the message that a check of an outage would send counts once" do
    @connection.destination.update_columns(health: "down", next_turn_at: Time.current)
    Cause.behind(:outage, @connection.destination).checks.create!(user: users(:one))
    travel 2.minutes

    assert_equal 1, standstill.waiting
  end

  test "a project hears only of its own messages" do
    travel 1.hour

    assert_nil Wire::Standstill.of(Project.create!(name: "Other"))
  end

  private
    def standstill
      Wire::Standstill.of(projects(:main))
    end
end
