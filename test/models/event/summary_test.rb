require "test_helper"

class Event::SummaryTest < ActiveSupport::TestCase
  {
    "a name" => [ "pull_request · opened", { action: "opened", pull_request: { title: "Add the wire" } }, "pull_request · opened", "Add the wire" ],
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
    assert_equal "Faster.", Event::Summary.new("Version 2", body, kind: "watched").detail
  end

  {
    "\n  Disk of DB-1 \n\nIt is   full." => "It is full.",
    "It is full. #{"a" * 100}" => "It is full. #{"a" * 65}...",
    "Disk of db-1" => nil,
    nil => nil
  }.each do |text, detail|
    test "the detail of a mail that says #{text.inspect.truncate(30)} is the first line that its name does not have" do
      body = { from: "ada@example.com", from_name: "Ada", to: "hidden@in.example.com", subject: "Disk of db-1", text: }.to_json

      assert_equal [ detail ], [ Event::Summary.new("Disk of db-1 · from ada@example.com", body, kind: "mail").detail ]
    end
  end
end
