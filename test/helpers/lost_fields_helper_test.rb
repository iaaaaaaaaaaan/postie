require "test_helper"

class LostFieldsHelperTest < ActionView::TestCase
  include VersionsHelper

  setup do
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
  end

  test "what is missing, with the kinds of events and where the value went" do
    freeze_time
    one = lost("body.sender.login", moved_to: "body.actor.login", topics: %w[ push star ])

    assert_equal "A field is missing from the events of github", missing_fields([ one ], sources(:github))
    assert_dom_equal "For about 3 hours, push and star events have come without <code>sender.login</code>, and with <code>actor.login</code> instead.", shape_change([ one ])
    assert_dom_equal "For about 3 hours, events have come without <code>sender.login</code>.", shape_change([ lost("body.sender.login", topics: [ " 1", " 2" ]) ])
    assert_match "push and other events have come", shape_change([ lost("body.sender.login", topics: [ "push", " 1" ]) ])
    assert_match "a, b, c, and 2 other kinds of events have come", shape_change([ lost("body.sender.login", topics: %w[ a b c d e ]) ])
  end

  test "fields that left other events, or at another time, each have a sentence" do
    freeze_time
    number = lost("body.number", topics: %w[ star ])

    assert_equal "2 fields are missing from the events of github", missing_fields([ lost("body.sender.login"), number ], sources(:github))
    assert_dom_equal "For about 3 hours, push events have come without <code>sender.login</code>. For about 3 hours, star events have come without <code>number</code>.", shape_change([ lost("body.sender.login"), number ])
    assert_dom_equal "For about 3 hours, push events have come without <code>sender.login</code>. For 5 minutes, push events have come without <code>number</code>.",
      shape_change([ lost("body.sender.login"), lost("body.number", since: 5.minutes.ago) ])
    assert_dom_equal "For about 3 hours, push and star events have come without <code>number</code>.", shape_change([ lost("body.number"), number ])
  end

  test "an object around a missing field goes without a word" do
    lost = [ lost("body.sender", read_as: [ "rule" ]), lost("body.sender.login") ]

    assert_equal "A field is missing from the events of github", missing_fields(lost, sources(:github))
    assert_no_match "<code>sender</code>", shape_change(lost) + shape_effect(lost, who: "This message")
  end

  HINT = "Choose another field, or a text to use when it is empty."

  {
    %w[ text ] => [ { "delivered" => 2, "failed" => 1, "pending" => 1 }, "so 2 messages went out with a blank and 1 message failed." ],
    %w[ text rule ] => [ { "delivered" => 2, "skipped" => 1 }, "so 2 messages went out with a blank and 1 event went nowhere." ],
    %w[ rule ] => [ { "skipped" => 3, "delivered" => 1 }, "so 1 message went out without it and 3 events went nowhere." ],
    %w[ unsure ] => [ { "skipped" => 3, "delivered" => 1 }, "so 1 message went out without it and up to 3 events went nowhere." ],
    %w[ thread ] => [ { "delivered" => 1 }, "so 1 message went out on its own, outside a thread." ]
  }.each do |read_as, (ended, words)|
    test "what became of the messages that miss the field as #{read_as.to_sentence}" do
      assert_dom_equal "This message reads <code>sender.login</code>, #{words} #{HINT}", effect(lost("body.sender.login", read_as:, event_ids: deliveries(**ended.symbolize_keys)))
    end
  end

  test "an event that lacks two fields counts once" do
    ids = deliveries(delivered: 3)

    assert_dom_equal "This message reads <code>a</code> and <code>b</code>, so 3 messages went out with blanks. #{HINT}", effect(lost("body.a", event_ids: ids), lost("body.b", event_ids: ids.first(2), read_as: [ "rule" ]))
  end

  test "a message that the destination did not take did not fail because of the blank" do
    failed, refused = deliveries(failed: 2)
    2.times { Delivery.find_by!(event_id: refused).attempts.create!(sent_at: Time.current, duration: 1, request_body: "{}", response_code: 404) }

    assert_dom_equal "This message reads <code>sender.login</code>, so 1 message failed. 1 message with a blank did not arrive. #{HINT}", effect(lost("body.sender.login", event_ids: [ failed, refused ]))
    assert_dom_equal "This message reads <code>sender.login</code>. 1 message with a blank did not arrive. #{HINT}", effect(lost("body.sender.login", event_ids: [ refused ]))
  end

  test "nothing happened yet" do
    assert_dom_equal "This message reads <code>a</code> and <code>b</code>, and has not missed them yet. #{HINT}", effect(lost("body.a"), lost("body.b"))
  end

  {
    %w[ settled settled ] => "This message no longer misses them.",
    %w[ silent silent ] => "This message no longer reads them, but it sends nothing for these events.",
    %w[ settled blank ] => "This message no longer reads them, but it goes out with a blank where it had none.",
    %w[ blank failing ] => "This message no longer reads them, but it fails for some events.",
    %w[ unknown unknown ] => "This message changed, and postie cannot tell whether it still misses them: it took too long, or no recent event is without them. " \
      "postie looks again when the next events come. Until then, Output in the editor shows what it sends."
  }.each do |standings, words|
    test "a message that a person changed, and that is now #{standings.to_sentence}" do
      assert_equal words, effect(*standings.zip(%w[ body.a body.b ]).map { |standing, path| lost(path, standing:) })
    end
  end

  test "an offer names the fields, and changes the objects around them as well" do
    fix = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login" }
    lost = fix.map { |path, moved_to| lost(path, moved_to:, fix:) }

    assert_equal fix, moves_of(lost)
    assert_equal "Use actor.login instead", use_instead(lost)
    assert_not_includes effect(*lost), HINT
    assert_nil moves_of([ lost("body.a", moved_to: "body.b") ])
  end

  private
    def effect(*lost) = shape_effect(lost, who: "This message")

    # The ids of new events with deliveries that ended like this, { status: count }.
    def deliveries(**ended)
      ended.flat_map { |status, count| Array.new(count) { events(:push).dup.tap { |event| event.save! && event.deliveries.sole.update!(status:) }.id } }
    end

    def lost(path, read_as: [ "text" ], topics: [ "push" ], event_ids: [], **attributes)
      LostField.new(connection: @connection, path:, read_as:, topics:, event_ids:, **{ since: 3.hours.ago, **attributes })
    end
end
