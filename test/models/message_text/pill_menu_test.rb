require "test_helper"
require "test_helpers/flow_parts_test_helper"

class MessageText::PillMenuTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  setup { Event.delete_all }

  test "a text can be cut after the start that most recent values share" do
    push = record(ref: "refs/heads/feat/cart")
    3.times { |n| record(ref: "refs/heads/main-#{n}") }

    assert_includes choices("body.ref", push), [ %(Text after "refs/heads/"), "feat/cart" ]
  end

  test "each choice has its result, and fits the kind of the value" do
    event = record(sha: "0f6bd3abc", title: "Fix it\nNow", tags: %w[ a b ], at: "2026-12-24T09:00:00Z", url: "https://example.com/1")

    assert_includes choices("body.sha", event), [ "First 7 characters", "0f6bd3a" ]
    assert_includes choices("body.title", event), [ "First line", "Fix it" ]
    assert_includes choices("body.tags", event), [ "Count", 2 ]
    assert_includes choices("body.at", event), [ "Date only", "2026-12-24" ]
    assert_includes titles("body.at", event), "Each reader's local time"
    assert_includes titles("body.title", event), "Link to url"
    assert_includes titles("body.tags", event), "For each item, one line"
  end

  # The result of a link is markup, and no value of an event is.
  test "a rule offers no format of the destination, since nothing would match it" do
    event = record(name: "Ana", url: "https://example.com/1")

    assert_equal [ "Format" ], menu("body.name", event, place: "rule").groups.keys
    assert_includes menu("body.name", event).groups.keys, "Slack"
  end

  test "a format of the text goes before a link, whose result is markup" do
    event = record(name: "Ana", url: "https://example.com/1")

    groups = menu("body.name", event, fns: [ link_to_url("body.url") ]).groups
    upper = groups["Format"].find { |choice| choice.title == "UPPER CASE" }

    assert_equal %w[ upper link ], upper.pill.formats.pluck("fn")
    assert_includes upper.ahead, "link"
    assert_not_includes groups.keys, "Slack"
  end

  test "a link leads to an address beside the value first, and of those to the one for a person" do
    issue = { title: "A", url: "https://api.example.com/1", html_url: "https://example.com/1" }
    event = record(url: "https://example.com", issue:)

    assert_equal %w[ body.issue.html_url body.issue.url event.link ], menu("body.issue.title", event).urls.first(3)
  end

  private
    def record(**body)
      sources(:shop).events.create!(headers: {}, body: body.to_json)
    end

    def menu(path, sample, fns: [], **)
      pill = MessageText::Pill.new(field(path, *fns))
      MessageText::PillMenu.new(pill, destination: Destination::Slack, sample:, events: Event.newest_first.to_a, **)
    end

    def choices(...)
      menu(...).groups.values.flatten.map { |choice| [ choice.title, choice.result ] }
    end

    def titles(...)
      choices(...).map(&:first)
    end
end
