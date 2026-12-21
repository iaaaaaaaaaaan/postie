require "test_helper"
require "test_helpers/lock_test_helper"

class ChangeConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    @source, @destination = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
  end

  teardown { [ RefusedRequest, Event, Destination, Source, Handle, Change ].each(&:delete_all) }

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

  test "a webhook that comes during a deletion, an undo or the press for either is delivered as ever" do
    @connection.update!(transform: sending("Another push"))
    @connection.delete_later

    { @connection => -> { undo(Change.last) }, @source => -> { @source.delete_later } }.each do |thing, change|
      changing = event = nil
      Change.transaction do
        Change.lease_connection.execute "LOCK TABLE changes IN EXCLUSIVE MODE"
        changing = Thread.new { change.call }
        wait_until_blocked 1
        event = Thread.new { Source.find(@source.id).then { it.receive(it.sample(it.sender)) } }
        assert event.join(5), "the webhook waits for #{thing.name}"
      end
      changing.join

      assert_equal [ @connection.id ], event.value.deliveries.reload.pluck(:connection_id)
    end
  end

  test "an undo and the end of the time for it leave a thing whole or gone, never half" do
    @source.delete_later
    deletion = Change.last
    deletion.update_columns(deletes_at: 1.second.ago)
    undone, _ = at_once(2) { |i| i.zero? ? undo(deletion) : Change.find(deletion.id).finish_deletion }

    assert_equal undone.nil?, Source.exists?(@source.id)
    assert_equal undone.nil?, Connection.exists?(@connection.id)
    assert_empty Change.leaving
  end

  test "an undo waits for a person who saves a watched URL at that moment, and throws nothing of that away" do
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)

    { { every: 30 } => [ "It changed again since.", 30, "Releases" ], { name: "Deploys" } => [ nil, 15, "Deploys" ] }.each do |saved, after|
      watch.change(every: 60)
      refusal = undo_during(Change.last, watch) { Watch.find(watch.id).change(saved) }

      assert_equal after, [ refusal, *watch.reload.then { [ it.every, it.name ] } ]
      watch.change(every: 15)
    end
  end

  test "an undo waits for a person who saves a handle at that moment, and throws nothing of that away" do
    person = users(:one)
    person.update_handles([ { kind: "github", name: "mina" } ])
    handle = person.handles.sole
    person.update_handles([ { kind: "github", name: "mina-park" } ])

    refusal = undo_during(Change.last, handle) { User.find(person.id).update_handles([ { kind: "github", name: "mina-kim" } ]) }

    assert_equal [ "It changed again since.", "mina-kim" ], [ refusal, handle.reload.name ]
  end

  private
    # Starts the undo when the save has come as far as the row of this part.
    def undo_during(change, part, &save)
      saving = undoing = nil
      part.class.transaction do
        part.class.lock.find(part.id)
        saving = Thread.new(&save)
        wait_until_blocked 1
        undoing = Thread.new { undo(change) }
        wait_until_blocked 2
      end
      assert saving.value
      undoing.value
    end

    def undo(change)
      Change::Undo.new(Change.find(change.id), by: User.first).run
    end

    # Starts them behind one lock, so that each comes as far as it can without the others.
    def at_once(count)
      threads = []
      Source.transaction do
        Source.lock(Change::LOCK).find(@source.id)
        threads = Array.new(count) { |i| Thread.new { yield i } }
        wait_until_blocked count
      end
      threads.map(&:value)
    end
end
