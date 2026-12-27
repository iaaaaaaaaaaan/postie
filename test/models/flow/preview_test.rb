require "test_helper"
require "test_helpers/flow_parts_test_helper"

class Flow::PreviewTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  setup do
    Event.delete_all
    @main, @tag, @star = record("push", ref: "main"), record("push", ref: "v1"), record("star", who: "Ana")
  end

  test "the newest event that goes through is the one to look at, unless a person chose another" do
    flow = flow_with(filter_step("s1", rule("body.ref", "is", "main")), send_step("s2", field("body.ref")))

    preview = preview_of(flow)
    assert_equal [ @main, "send", { "text" => "main" } ], [ preview.event, preview.status, preview.payload ]
    assert_equal %w[ skip skip send ], [ @star, @tag, @main ].map { |event| preview.status_of(event) }

    chosen = preview_of(flow, event_id: @tag.id)
    assert_equal [ @tag, "skip", "s1" ], [ chosen.event, chosen.status, chosen.stopped_at ]
    assert_equal({ "left" => "v1", "ok" => false, "checked" => true }, chosen.rule("s1", 0))
  end

  test "it says the same as what goes out" do
    flow = flow_with(send_step("s2", words("*"), field("body.ref"), words("* & more")))

    [ @main, @tag, @star ].each do |event|
      sent = Transform.run_event(flow.to_transform, event, "slack")
      assert_equal sent.payload, preview_of(flow, event_id: event.id).payload
    end
  end

  test "a field in a Send that the event does not come to shows the first event that does" do
    flow = flow_with
    route = flow.add_step("route", place: "top")
    one = flow.add_case(route["id"], rules: [ rule("body.ref", "is", "main") ])
    flow.write_text one["steps"].sole, MessageText.new([ field("body.ref") ])
    pill = flow.text_of(flow.sends.sole).pills.sole

    preview = preview_of(flow, event_id: @star.id)

    assert_equal [ @main, "main" ], [ preview.sample_of("s3"), preview.value_of(pill, "s3") ]
    assert preview.took?("s1", "otherwise")
  end

  test "the fields in the text for each item show the first item, and a rule the values that the events have" do
    order = record("order", lines: [ { sku: "A-1" }, { sku: "B-2" } ])
    message = send_step("s2", each_of("body.lines", field("sku"), id: "e1"))
    flow = flow_with(filter_step("s1", rule("event.kind", "is not", "none")), message)

    preview = preview_of(flow, event_id: order.id)

    assert_equal "A-1", preview.value_of(MessageText::Pill.new(field("sku")), "s2", list: "body.lines")
    assert_equal %w[ order star push ], preview.seen_at(Flow::Rule.new(flow.rules.sole))
  end

  test "text of a webhook is never markup" do
    event = record("push", ref: "<!channel> *bold*")

    preview = preview_of(flow_with(send_step("s2", field("body.ref"))), event_id: event.id)

    assert_equal [ "text" ], preview.pieces.pluck("t").uniq
    assert_equal "<!channel> bold", preview.pieces.pluck("text").join
  end

  test "a flow that cannot run says why, and so does one that is too large" do
    wrong = preview_of(flow_with(filter_step("s1", rule("body.ref", "sounds like", "main"))))
    assert_equal [ "error", '"sounds like" is not a rule.' ], [ wrong.status, wrong.message ]

    large = preview_of(flow_with(send_step("s2", words("x" * Transform::MAX_SIZE))))
    assert_equal [ "error", "The transform is larger than 64 KB." ], [ large.status, large.message ]
  end

  private
    def record(topic, **body)
      sources(:github).events.create!(headers: {}, body: body.to_json, topic:)
    end

    def flow_with(*steps)
      Flow.new({ "steps" => steps }, "slack")
    end

    def preview_of(flow, **)
      Flow::Preview.new(flow, Event.newest_first.to_a, **)
    end
end
