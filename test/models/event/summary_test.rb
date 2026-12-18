require "test_helper"

class Event::SummaryTest < ActiveSupport::TestCase
  {
    "a GitHub event with an action" => [ { "X-GitHub-Event" => "pull_request" }, { action: "opened", pull_request: { title: "Add the wire" } }, "pull_request · opened", "Add the wire" ],
    "a GitHub event without one" => [ { "x-github-event" => "push" }, { ref: "refs/heads/main" }, "push", "refs/heads/main" ],
    "an empty GitHub header" => [ { "x-github-event" => "" }, { type: "invoice.paid" }, "invoice.paid", nil ],
    "a long GitHub header" => [ { "x-github-event" => "a" * 100 }, {}, "#{"a" * 77}...", nil ],
    "a long key" => [ {}, { "k" * 100 => 1 }, "#{"k" * 37}... 1", nil ],
    "a type" => [ {}, { id: "evt_1", type: "invoice.paid" }, "invoice.paid", "evt_1" ],
    "a type that is no text" => [ {}, { type: 3, level: nil }, "type 3 · level null", nil ],
    "values" => [ {}, { check: { name: "api", up: false }, region: "eu" }, "check.name api · check.up false", "eu" ],
    "a long value" => [ {}, { note: "a" * 30 }, "note #{"a" * 15}...", nil ],
    "a list" => [ {}, [ [], { id: 7 } ], "1.id 7", nil ],
    "one value" => [ {}, 42, "42", nil ],
    "nothing in it" => [ {}, {}, "event", nil ],
    "null" => [ {}, nil, "event", nil ]
  }.each do |content, (headers, body, title, detail)|
    test "an event with #{content}" do
      summary = Event::Summary.new(headers, body.to_json)

      assert_equal [ title, detail ], [ summary.title, summary.detail ]
    end
  end

  test "the detail is a value that tells the event from others" do
    body = { url: "https://example.com", sha: "a1" * 20, at: "2026-12-11T12:00:00Z", text: "long " * 20, event: "Deploy", nested: { deep: { name: "too deep" }, name: "web" } }

    assert_equal "web", Event::Summary.new({ "x-github-event" => "deploy" }, body.to_json).detail
  end

  test "an event whose body is too large to read has the name that its headers give" do
    assert_equal [ "push", nil ], Event::Summary.new({ "x-github-event" => "push" }, nil).then { [ it.title, it.detail ] }
    assert_equal "event", Event::Summary.new({}, nil).title
  end
end
