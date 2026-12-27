require "test_helper"
require "test_helpers/lock_test_helper"

class ChangeConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    @source, @destination = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
  end

  teardown { [ RefusedRequest, Event, Destination, Source, Change ].each(&:delete_all) }

  test "two presses at the same moment undo a change once" do
    @source.update!(name: "GitHub main")
    made = Change.last

    assert_equal [ "It is undone already.", nil ], at_once(2) { undo(made) }.sort_by(&:to_s).reverse
    assert_equal [ "github", 1 ], [ @source.reload.name, Change.where.not(undoes_id: nil).count ]
  end

  test "the log says what a change replaced, also when the page was older than that" do
    page = Source.find(@source.id)
    @source.update!(name: "a")
    page.update!(name: "b")

    assert_equal [ "a", "b" ], Change.last.aspects.sole.then { [ it.was.text, it.is.text ] }
  end

  test "a deletion waits for a person who takes it back in the last moment, and then deletes nothing" do
    event = @source.events.create!(headers: {}, body: "{}")
    @source.delete_later
    deletion = Change.last
    ending = nil

    ApplicationRecord.transaction do
      assert_nil undo(deletion)
      travel Deletable::TIME_TO_TAKE_BACK + 1.second
      ending = Thread.new { Change.find(deletion.id).finish_deletion }
      wait_until_blocked 1
    end
    ending.value

    assert_equal [ @connection ], event.deliveries.reload.map(&:connection)
    assert_empty Change.leaving
  end

  test "while postie deletes what belongs to a source, other webhooks come in, and nobody brings back what is left" do
    3.times { @source.events.create!(headers: {}, body: "{}") }
    @source.delete_later
    deletion = Change.last
    travel Deletable::TIME_TO_TAKE_BACK + 1.second

    stopping_after_the_first_batch(deletion) do
      receipt = Thread.new { sources(:shop).then { |shop| shop.receive(shop.sample(shop.sender)) } }
      assert receipt.join(5), "a webhook waits for the deletion"
      assert_instance_of Event, receipt.value
      assert_nil Source.at(@source.token).first
      assert_equal "The time to take it back is over.", undo(deletion)
    end
    assert_equal 2, @connection.deliveries.count
    assert @source.events.exists?

    deletion.reload.finish_deletion
    assert_not Source.exists?(@source.id)
    assert_empty @source.events
    assert_empty Change.leaving
  end

  test "an undo waits for a person who saves the same thing at that moment, and throws nothing of that away" do
    @source.update!(name: "GitHub main")
    change = Change.last
    undoing = nil

    while_nobody_else_writes do
      undoing = Thread.new { undo(change) }
      wait_until_blocked 1
      Source.find(@source.id).update!(name: "GitHub all")
    end

    assert_equal [ "It changed again since.", "GitHub all" ], [ undoing.value, @source.reload.name ]
  end

  private
    # As when postie ends at that moment.
    def stopping_after_the_first_batch(deletion)
      left = Delivery.count - 1

      stub_const(ApplicationRecord, :BATCH, 1) do
        stub_const(ApplicationRecord, :PAUSE, 1.hour) do
          ending = Thread.new { Change.find(deletion.id).finish_deletion }
          Timeout.timeout(5) { sleep 0.01 until Delivery.uncached { Delivery.count } == left }
          yield
          ending.kill.join
        end
      end
    end

    def undo(change)
      Change::Undo.new(Change.find(change.id), by: User.first).run
    end

    # Starts them behind one lock, so that each comes as far as it can without the others.
    def at_once(count)
      threads = []
      while_nobody_else_writes do
        threads = Array.new(count) { |i| Thread.new { yield i } }
        wait_until_blocked count
      end
      threads.map(&:value)
    end
end
