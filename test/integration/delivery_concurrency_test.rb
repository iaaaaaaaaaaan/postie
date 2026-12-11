require "test_helper"
require "test_helpers/slack_test_helper"

class DeliveryConcurrencyTest < ActiveSupport::TestCase
  include SlackTestHelper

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

  test "a job leaves a delivery that another connection holds" do
    Delivery.transaction do
      Delivery.lock.find(@delivery.id)

      assert start_job.join(5), "the job waits for the other connection"
    end

    assert_empty @slack.messages
    assert @delivery.reload.pending?
  end

  test "two jobs for the same delivery at the same moment send one message" do
    first = start_job
    assert @slack.messages.pop(timeout: 5), "the first job sends no message"

    second = start_job
    second.join(2)
    @gate.close

    [ first, second ].each(&:value)
    assert_empty @slack.messages
    assert @delivery.reload.delivered?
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

  private
    def start_job
      Thread.new { DeliveryJob.perform_now(@delivery.id) }
    end
end
