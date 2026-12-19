require "test_helper"

class LostFieldsHelperTest < ActionView::TestCase
  include VersionsHelper

  setup do
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
  end

  test "what changed, with the kinds of events and where the value went" do
    freeze_time
    one = lost("body.sender.login", moved_to: "body.actor.login", topics: %w[ push star ])

    assert_dom_equal "Since about 3 hours ago, push and star events come without <code>sender.login</code>, and with <code>actor.login</code> instead.", shape_change([ one ])
    assert_dom_equal "Since about 3 hours ago, events come without <code>sender.login</code>.", shape_change([ lost("body.sender.login", topics: [ "" ]) ])
    assert_match "a, b, c, and 2 other kinds of events come", shape_change([ lost("body.sender.login", topics: %w[ a b c d e ]) ])
  end

  {
    "text" => [ { "delivered" => 2, "failed" => 1, "pending" => 1 }, "so 2 messages went out with a blank and 1 message failed." ],
    "rule" => [ { "skipped" => 3, "delivered" => 1 }, "so 3 events went nowhere." ],
    "thread" => [ { "delivered" => 1 }, "so 1 message went out on its own, outside a thread." ]
  }.each do |read_as, (ended, words)|
    test "what became of the messages when a #{read_as} misses the field" do
      events = ended.flat_map { |status, count| Array.new(count) { events(:push).dup.tap { |event| event.save! && event.deliveries.sole.update!(status:) } } }

      assert_dom_equal "This message reads <code>sender.login</code>, #{words}", shape_effect([ lost("body.sender.login", read_as:, event_ids: events.map(&:id)) ], who: "This message")
    end
  end

  test "nothing went out blank yet" do
    assert_dom_equal "This message reads <code>a</code> and <code>b</code>. Nothing went out blank yet.", shape_effect([ lost("body.a"), lost("body.b") ], who: "This message")
  end

  test "an offer needs a new place for every field" do
    moved = lost("body.ends", moved_to: "body.items.*.ends")

    assert_equal({ "body.ends" => "body.items.*.ends" }, moves_of([ moved ]))
    assert_equal "Use items.0.ends instead", use_instead([ moved ])
    assert_nil moves_of([ moved, lost("body.a") ])
  end

  private
    def lost(path, read_as: "text", topics: [ "push" ], event_ids: [], **attributes)
      LostField.new(connection: @connection, path:, read_as:, topics:, event_ids:, since: 3.hours.ago, **attributes)
    end
end
