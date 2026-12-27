require "test_helper"

class DeletableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source, @destination, @person = sources(:github), destinations(:deploys), users(:one)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    Current.session = @person.sessions.create!
  end

  test "a deletion takes effect after the time to take it back, with all that came in meanwhile" do
    @source.delete_later
    assert_enqueued_with(job: DeletionJob, args: [ Change.last.id ], at: Change.last.deletes_at)

    travel 29.seconds
    assert_instance_of Event, @source.receive(@source.sample(@source.sender)), "a source works until it goes"
    assert_equal 1, Delivery.count
    Change.last.finish_deletion
    assert Source.exists?(@source.id)

    travel 2.seconds
    perform_enqueued_jobs only: DeletionJob
    assert_equal [ 0, 0, 1 ], [ Source.where(id: @source.id).count, Connection.count, Destination.count ]

    deletion = Change.last
    assert_equal [ "deleted the source", "one@example.com", nil ], [ deletion.did, deletion.actor_name, deletion.deletes_at ]
    assert_equal [ "Connections", "github to deploys" ], deletion.aspects.last.then { [ it.label, it.was.text ] }
    assert_includes Change.at(@destination.change_place), deletion
    assert_equal "Its events and connections went with it.", Change::Undo.new(deletion, by: @person).run
  end

  test "a deletion that is taken back deletes nothing, and can be made again" do
    [ @source, @destination, @connection ].each do |thing|
      thing.delete_later
      deletion = Change.last

      assert_nil Change::Undo.new(deletion, by: users(:two)).run
      assert_equal [ deletion, "undid “Deleted by one@example.com” on" ], Change.last.then { [ it.undoes, it.did ] }

      travel 1.minute
      Change.finish_deletions
      perform_enqueued_jobs only: DeletionJob
      assert thing.class.exists?(thing.id)
      assert_empty Change.leaving

      assert_difference(-> { Change.leaving.count }) { thing.delete_later }
      assert_equal "It is undone already.", Change::Undo.new(deletion.reload, by: @person).run
      assert_nil Change::Undo.new(Change.last, by: @person).run
    end
  end

  test "when the time is over, a connection cannot move away from a destination that goes, and sends nothing more" do
    event = @source.receive(@source.sample(@source.sender))
    elsewhere = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    @destination.delete_later
    travel 31.seconds

    connection = Connection.find(@connection.id)
    assert_not connection.update(destination: elsewhere)
    assert_equal [ "This connection is deleted." ], connection.errors.full_messages
    assert_empty @source.receive(@source.sample(@source.sender)).deliveries

    Delivery.delete_all # As the first batches do, while the connection is still there.
    assert_equal :connection_deleted, Event.find(event.id).undelivered_state
    assert_equal 0, Event.find(event.id).send_late
  end

  test "a second press gives no more time" do
    @source.delete_later
    at = Change.last.deletes_at
    travel 10.seconds

    assert_no_difference(-> { Change.count }) { @source.delete_later }
    assert_equal at, Change.last.deletes_at
  end

  test "the minutely task finishes a deletion whose job was lost" do
    @source.delete_later
    clear_enqueued_jobs
    Change.finish_deletions
    assert_no_enqueued_jobs

    travel 1.minute
    Change.finish_deletions
    perform_enqueued_jobs only: DeletionJob
    assert_not Source.exists?(@source.id)
  end

  test "a connection that goes with its source is no deletion that waits" do
    @connection.delete_later
    deletion = Change.last
    @source.destroy!

    travel 1.minute
    deletion.finish_deletion
    assert_empty Change.leaving
    assert_equal "Its deliveries went with it.", Change::Undo.new(deletion.reload, by: @person).run
  end

  test "nothing new connects to what is about to go, and what is connected can change" do
    @source.delete_later
    connection = Connection.new(source: @source, destination: @destination, transform: sending("A push"))

    assert_not connection.save
    assert_equal [ "Source is about to be deleted. Take that back first." ], connection.errors.full_messages
    assert @connection.reload.update(transform: sending("Another push"))
  end

  test "an undo does not move a connection back to what is about to go" do
    @connection.update!(source: sources(:shop))
    moved = Change.last
    @source.delete_later

    assert_equal "Source is about to be deleted. Take that back first.", Change::Undo.new(moved, by: @person).run
  end
end
