require "test_helper"

class Source::ExamplesTest < ActiveSupport::TestCase
  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "the recent events are there whatever their topic, with the newest of each other topic, and of those without one" do
    ping, _, plain, star, issue, _, *recent = record("ping", nil, nil, "star", "issues", "push", "push", "star", "push")
    sources(:shop).events.create!(headers: {}, body: "{}", topic: "push")

    stub_const Source::Examples, :RECENT, 3 do
      assert_equal [ [ "push", recent.values_at(2, 0) ], [ "star", [ recent[1] ] ], [ "issues", [ issue ] ], [ nil, [ plain ] ], [ "ping", [ ping ] ] ], shown(@source.examples)
      assert_equal [ recent[0].id, recent[1].id, nil, plain.id, nil ], @source.examples.map(&:older)
      assert_operator star.id, :<, recent[1].id
      stub_const(Source::Examples, :TOPICS, 1) { assert_equal [ "push" ], @source.examples.map(&:topic) }
    end
  end

  test "a topic whose newest event is too large gives the newest that fits, and says so" do
    _, small = record("push", "push")
    record "push", body: JSON.generate(pad: "x" * Source::Examples::LARGEST)
    record "export", body: JSON.generate(pad: "<" * (Source::Examples::LARGEST / 3))
    plain = record(nil).sole

    stub_const(Source::Examples, :RECENT, 0) { assert_equal [ [ nil, [ plain ], false ], [ "export", [], true ], [ "push", [ small ], true ] ], @source.examples.map { [ it.topic, it.events, it.missed ] } }
  end

  test "when all together are too large, most topics have an event, and no recent one is missing between two others" do
    _, export, star, ping, push = { push: 10, export: 90, star: 1, ping: 2, "push " => 10 }.map { |topic, size| record(topic.to_s.strip, body: JSON.generate(pad: "x" * size.kilobytes)).sole }

    stub_const Source::Examples, :TOGETHER, 100.kilobytes do
      assert_equal [ [ "push", [ push ] ], [ "ping", [ ping ] ], [ "star", [ star ] ], [ "export", [] ] ], shown(@source.examples)
      assert_equal [ push.id, nil, nil, nil ], @source.examples.map(&:older)
      assert_equal [ export ], @source.examples(also: export.id).last.events, "the one that a person came for goes before all others"
    end

    Event.delete_all
    _, _, newest = [ 1, 50, 1 ].map { |size| record("push", body: JSON.generate(pad: "x" * size.kilobytes)).sole }
    stub_const(Source::Examples, :TOGETHER, 30.kilobytes) { assert_equal [ [ newest ], newest.id ], @source.examples.sole.then { [ it.events, it.older ] } }
  end

  test "the limit of all together counts < > & as the six bytes each that the editor gets" do
    _, second, third = record("push", "push", "push", body: JSON.generate(text: "<&>" * 100))

    stub_const(Source::Examples, :TOGETHER, third.envelope.to_json.bytesize * 2) { assert_equal [ [ "push", [ third, second ] ] ], shown(@source.examples) }
  end

  test "an event that a person comes for is there too, and the older ones still go on from the newest" do
    asked, _, _, newest = record("push", "push", "push", "push")

    stub_const Source::Examples, :RECENT, 1 do
      group = @source.examples(also: asked.id.to_s).sole
      assert_equal [ [ newest, asked ], newest.id ], [ group.events, group.older ]
      assert_equal [ newest ], @source.examples(also: sources(:shop).events.create!(headers: {}, body: "{}", topic: "push").id).sole.events
    end
  end

  test "the older events of a topic come some at a time" do
    first, second, _, third, newest = record("push", "push", "issues", "push", "push")
    plain, last = record(nil, nil)

    assert_equal [ [ third, second ], second.id ], @source.examples_before(newest, 2).then { [ it.events, it.older ] }
    assert_equal [ [ first ], nil ], @source.examples_before(second, 2).then { [ it.events, it.older ] }
    assert_equal [ [ plain ], nil ], @source.examples_before(last, 2).then { [ it.events, it.older ] }
  end

  test "the recent kind is that of the newest event that the editor gets, also when the source has another" do
    assert_nil @source.recent_kind
    @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    assert_equal "github", @source.recent_kind

    @source.receive(Webhook.new(body: { object: "event", type: "invoice.paid" }.to_json))
    assert_equal "stripe", @source.recent_kind
    @source.events.create!(headers: {}, body: { monitor: "api", status: "down", pad: "x" * Source::Examples::LARGEST }.to_json)
    assert_equal "stripe", @source.recent_kind
    @source.receive(Webhook.new(body: { hello: "postie" }.to_json))
    assert_equal "generic", @source.recent_kind
  end

  test "the recent kind of an event that takes more memory than a transform has is unknown" do
    event = @source.events.create!(headers: {}, body: { object: "event", items: [ {} ] * 600_000 }.to_json)

    assert_equal [ event ], @source.examples.sole.events
    assert_nil @source.recent_kind
  end

  private
    def record(*topics, body: "{}")
      topics.map { |topic| @source.events.create!(headers: {}, body:, topic:) }
    end

    def shown(groups) = groups.map { [ it.topic, it.events ] }
end
