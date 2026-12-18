require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/lock_test_helper"

class WatchConcurrencyTest < ActiveSupport::TestCase
  include EndpointTestHelper, LockTestHelper

  self.use_transactional_tests = false

  setup do
    @gate = Queue.new
    @ids = [ 1 ]
    @site = start_endpoint do
      @gate.pop if @gated
      [ 200, {}, [ JSON.generate(@ids.map { |id| { id: } }) ] ]
    end
    @watch = Watch.for_new_source(name: "Releases", url: @site.url).tap(&:save!)
    Watch.look_at(@watch.id)
    @site.requests.clear
    @ids = [ 2, 1 ]
    @gated = true
  end

  teardown do
    @gate.close
    [ Event, Destination, Source, Watch ].each(&:delete_all)
  end

  test "two looks at the same moment make one event of an item" do
    first = Thread.new { Watch.look_at(@watch.id)&.note }
    @site.requests.pop

    assert_nil Watch.look_at(@watch.id)
    @gate << true

    assert_equal "1 new item became an event.", first.value
    assert_equal 1, @watch.source.events.count
  end

  test "a change of the URL waits for a look that runs, and starts over after it" do
    look = Thread.new { Watch.look_at(@watch.id) }
    @site.requests.pop
    change = Thread.new { Watch.find(@watch.id).change(url: "#{@site.url}/others") }
    wait_until_blocked 1
    @gate << true

    assert_equal [ true, true ], [ look.value.passed, change.value ]
    assert_equal [ nil, 0, "#{@site.url}/others" ], @watch.reload.then { [ it.looked_at, it.seen_items.count, it.url ] }
  end

  { "a look" => ->(watch) { Watch.look_at(watch.id).passed? }, "sending the newest item" => ->(watch) { watch.send_newest.persisted? } }.each do |what, work|
    test "a person who deletes the source during #{what} waits for it" do
      running = Thread.new { work.call(Watch.find(@watch.id)) }
      @site.requests.pop
      deletion = Thread.new { Source.find(@watch.source_id).destroy! }
      wait_until_blocked 1
      @gate << true

      assert running.value
      deletion.value
      assert_not Watch.exists?(@watch.id)
    end
  end
end
