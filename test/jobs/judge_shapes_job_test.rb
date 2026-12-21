require "test_helper"

class JudgeShapesJobTest < ActiveJob::TestCase
  test "one judge at a time, after any delivery that waits" do
    job = JudgeShapesJob.new

    assert_operator job.priority, :>, DeliveryJob.new(1).priority.to_i
    assert_equal [ 1, :discard ], [ job.concurrency_limit, job.class.concurrency_on_conflict ]
    assert_equal job.concurrency_key, JudgeShapesJob.new.concurrency_key
  end

  test "it looks at the events of each source that has a connection" do
    Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))

    travel_to(1.minute.from_now) { JudgeShapesJob.perform_now } # it leaves the events of the last seconds alone

    assert_equal events(:push).source.events.maximum(:id), sources(:github).shapes.find_by!(topic: "").last_event_id
  end
end
