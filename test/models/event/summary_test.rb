require "test_helper"

class Event::SummaryTest < ActiveSupport::TestCase
  {
    "a name" => [ "pull_request · opened", { action: "opened", pull_request: { title: "Add the wire" } }, "pull_request · opened", "Add the wire" ],
    "a title after its state" => [ "pull_request · synchronize", { pull_request: { node_id: "PR_kwDOWiRA0M8", state: "open", title: "Add the wire" } }, "pull_request · synchronize", "Add the wire" ],
    "a title in a later part" => [ "pull_request_review · submitted", { review: { state: "commented" }, pull_request: { title: "Add the wire" } }, "pull_request_review · submitted", "Add the wire" ],
    "a long title, with a long name in it" => [ "issues · opened", { issue: { title: "Bump github.com/acme/orders-export-for-large-stores from 1.4 to 1.5" } }, "issues · opened", "Bump github.com/acme/orders-export-fo..." ],
    "an ID that only the API of its sender knows" => [ "star · created", { repository: { node_id: "R_kgDOWiRA0M", owner_node_id: "U_kgDOWiRA0M", name: "web" } }, "star · created", "web" ],
    "a name and a type" => [ "push", { type: "commit" }, "push", "commit" ],
    "a long name" => [ "a" * 100, {}, "#{"a" * 77}...", nil ],
    "a long key" => [ nil, { "k" * 100 => 1 }, "#{"k" * 37}... 1", nil ],
    "a type" => [ nil, { id: "evt_1", type: "invoice.paid" }, "invoice.paid", "evt_1" ],
    "a type that is no text" => [ nil, { type: 3, level: nil }, "type 3 · level null", nil ],
    "values" => [ nil, { check: { name: "api", up: false }, region: "eu" }, "check.name api · check.up false", "eu" ],
    "a long value" => [ nil, { note: "a" * 30 }, "note #{"a" * 15}...", nil ],
    "a list" => [ nil, [ [], { id: 7 } ], "1.id 7", nil ],
    "text" => [ nil, "Deploy 2.10 is done. #{"a" * 80}", "Deploy 2.10 is done. #{"a" * 56}...", nil ],
    "an empty text" => [ nil, "", "event", nil ],
    "one value" => [ nil, 42, "42", nil ],
    "nothing in it" => [ nil, {}, "event", nil ],
    "null" => [ nil, nil, "event", nil ]
  }.each do |content, (name, body, title, detail)|
    test "an event with #{content}" do
      summary = Event::Summary.new(name, body.to_json)

      assert_equal [ title, detail ], [ summary.title, summary.detail ]
    end
  end

  test "the detail is a value that tells the event from others" do
    body = { url: "https://example.com", sha: "a1" * 20, at: "2026-12-11T12:00:00Z", text: "long " * 20, event: "Deploy", nested: { deep: { name: "too deep" }, name: "web" } }

    assert_equal "web", Event::Summary.new("deploy", body.to_json).detail
  end

  test "an event whose body is too large to read has its name" do
    assert_equal [ "push", nil ], Event::Summary.new("push", nil).then { [ it.title, it.detail ] }
    assert_equal "event", Event::Summary.new(nil, nil).title
  end

  test "the id of an item says nothing, so what comes after it does" do
    body = { id: "post-2", title: "Version 2", link: "https://example.com/v2", summary: "Faster." }.to_json

    assert_equal "post-2", Event::Summary.new("Version 2", body).detail
    assert_equal "Faster.", Event::Summary.new("Version 2", body, item: true).detail
  end

  test "a title that is the name already is not said again, however long it is" do
    title = "Version 2 #{"reads the title of an event " * 4}"

    assert_equal "Faster.", Event::Summary.new(title, { title:, summary: "Faster." }.to_json, item: true).detail
  end
end
