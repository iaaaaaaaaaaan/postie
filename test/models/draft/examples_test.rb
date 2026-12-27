require "test_helper"

# The events have ids from 1 on, so that a test can name them.
class Draft::ExamplesTest < ActiveSupport::TestCase
  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "a kind shows its three newest events, and the chosen one below the others" do
    5.times { record "push" }

    assert_equal [ [ 5, 4, 3 ], nil, true ], shown
    assert_equal [ [ 5, 4, 3 ], 1, true ], shown(event_id: 1)
    assert_equal [ [ 5, 4, 3 ], nil, true ], shown(event_id: 4)
    assert_equal [ [ 4, 3, 2 ], 1, false ], shown(event_id: 1, newest_id: "4")
  end

  test "a person sees as many as they ask for" do
    20.times { record "push" }

    stub_const(Draft::Examples, :RECENT, 5) do
      assert_equal [ (8..20).to_a.reverse, nil, true ], shown(counts: { "push" => "13" })
      assert_equal [ (1..20).to_a.reverse, nil, false ], shown(counts: { "push" => "23" })
    end
  end

  test "the recent events are there whatever their kind, with the newest of each kind, and of those without one" do
    [ "ping", nil, *[ "push" ] * 10, "star" ].each { |topic| record topic }

    stub_const(Draft::Examples, :RECENT, 6) do
      assert_equal [ 13, *(8..12).to_a.reverse, 2, 1 ], examples.events.map(&:id)
      assert_equal [ "star", "push", nil, "ping" ], examples.kinds.map(&:topic)
    end
  end

  test "a kind whose newest event is too large shows the newest that fit, and the page says so" do
    record "push"
    record "push", size: Draft::Examples::LARGEST
    record "export", size: Draft::Examples::LARGEST

    assert_equal [ [ "push", [ 1 ] ] ], examples.kinds.map { |kind| [ kind.topic, kind.shown.map(&:id) ] }
    assert_equal [ "export", "push" ], examples.too_large.sort
  end

  test "when all together are too large, the chosen event goes first, and then the newest of each kind" do
    [ "push", "star", "push", "ping", "push" ].each { |topic| record topic, size: 30.kilobytes }

    stub_const(Draft::Examples, :TOGETHER, 100.kilobytes) do
      assert_equal [ 5, 4, 2 ], examples.events.map(&:id)
      assert_equal [ 5, 4, 1 ], examples(event_id: 1).events.map(&:id)
    end
  end

  test "a draft without a source has no events" do
    @source = nil

    assert_empty examples.events
  end

  private
    def record(topic, size: 0)
      id = Event.count + 1
      @source.events.create!(id:, headers: {}, body: { pad: "x" * size }.to_json, topic:)
    end

    def examples(**)
      Draft::Examples.new(@source, **)
    end

    def shown(**)
      kind = examples(**).kinds.sole
      [ kind.shown.map(&:id), kind.kept&.id, kind.more ]
    end
end
