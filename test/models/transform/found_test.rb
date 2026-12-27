require "test_helper"

# What a run says of the fields that it looked for, from which LostField learns.
class Transform::FoundTest < ActiveSupport::TestCase
  A = { "body.a" => true }
  LINES = [ { t: "each", list: { path: "body.lines", fns: [] }, sep: "", parts: [ { t: "value", value: { path: "who.name", fns: [] } }, { t: "each", list: { path: "tags", fns: [] }, sep: "", parts: [ { t: "value", value: { path: "", fns: [] } } ] } ] } ]

  # The body of an event, with a, and what the run found besides that.
  {
    "a value" => [ "body.b", { b: "x" }, { "body.b" => true } ],
    "null, which the sender still sends" => [ "body.b", { b: nil }, { "body.b" => true } ],
    "an empty text" => [ "body.b", { b: "" }, { "body.b" => true } ],
    "no such field" => [ "body.b", {}, { "body.b" => false } ],
    "a field in an object" => [ "body.who.name", { who: { name: "Ana" } }, { "body.who.name" => true } ],
    "an object with other fields" => [ "body.who.name", { who: { login: "ana" } }, { "body.who.name" => false } ],
    "a text where the object was" => [ "body.who.name", { who: "ana" }, { "body.who.name" => false } ],
    "no such object" => [ "body.who.name", {}, { "body.who.name" => false } ],
    "null for the object, which says nothing of its fields" => [ "body.who.name", { who: nil }, {} ],
    "an empty object" => [ "body.who.name", { who: {} }, {} ],
    "an empty text for the object" => [ "body.who.name", { who: "" }, {} ],
    "an item of a list" => [ "body.lines.1.name", { lines: [ {}, { name: "x" } ] }, { "body.lines.1.name" => true } ],
    "a list with fewer items" => [ "body.lines.1.name", { lines: [ { name: "x" } ] }, {} ],
    "a header" => [ "headers.x-event", {}, { "headers.x-event" => false } ]
  }.each do |name, (path, body, found)|
    test "#{name} at #{path}" do
      assert_equal A.merge(found), found_by({ path: "body.a" }, { path: }, body:)
    end
  end

  test "a field in the items of a list is there when any item has it, and nobody can tell without items" do
    all = { "body.lines" => true, "body.lines.*.who.name" => true, "body.lines.*.tags" => true, "body.lines.*.tags.*" => true }

    {
      [ { who: { name: "Ana" }, tags: [ "x" ] } ] => all,
      [ { sku: 1 }, { who: { name: "Ana" }, tags: [ "x" ] } ] => all,
      [ { sku: 1 }, { who: { login: "ana" }, tags: [] } ] => { "body.lines" => true, "body.lines.*.who.name" => false, "body.lines.*.tags" => true },
      [] => { "body.lines" => true }
    }.each { |lines, found| assert_equal A.merge(found), run_on({ a: 1, lines: }, *text("body.a"), *LINES).found, lines.inspect }
    assert_equal A.merge("body.lines" => false), run_on({ a: 1 }, *text("body.a"), *LINES).found
  end

  test "what postie itself says of an event is no field that a sender can leave out" do
    assert_equal A, run_on({ a: 1 }, *text("body.a"), *text("event.what"), *text("source.name")).found
  end

  test "a value with a text for when it is empty misses nothing, but the URL of its link does" do
    link = { fn: "link", url: { path: "body.url", fns: [] } }

    assert_equal({ "body.url" => false }, run_on({ a: 1 }, { t: "value", value: { path: "body.b", fns: [ { fn: "fallback", value: "someone" }, link ] } }).found)
  end

  test "a run looks only for the fields on its way, whatever comes of it" do
    rule = ->(path, op, right = nil) { { value: { path:, fns: [] }, op:, right: }.compact }
    send = ->(id, path) { [ { id:, type: "send", fields: { text: text(path) } } ] }
    flow = { steps: [
      { id: "f1", type: "filter", match: "all", rules: [ rule.("body.kind", "is not empty") ] },
      { id: "r1", type: "route", otherwise: send.("s3", "body.c"), cases: [
        { id: "c1", match: "all", rules: [ rule.("body.kind", "is", "a") ], steps: send.("s1", "body.a") },
        { id: "c2", match: "any", rules: [ rule.("body.kind", "is", "b"), rule.("body.size", "is", "1") ], steps: send.("s2", "body.b") }
      ] }
    ] }

    {
      { kind: "a", a: 1 } => [ Transform::Sent, { "body.kind" => true, "body.a" => true } ],
      { kind: "b" } => [ Transform::Failed, { "body.kind" => true, "body.size" => false, "body.b" => false } ],
      { size: 2, c: 1 } => [ Transform::Skipped, { "body.kind" => false } ]
    }.each do |body, (outcome, found)|
      result = Transform.run(flow, envelope(body), "slack")

      assert_instance_of outcome, result
      assert_equal found, result.found
    end
    assert_equal %w[ body.a body.b body.c body.kind body.size ], Transform.fields_in(flow).uniq.sort
  end

  test "a flow is known to read each field that a run looks for" do
    body = { a: 1, lines: [ { who: { name: "Ana" }, tags: [ "x" ] } ] }
    flow = { steps: [ { id: "s1", type: "send", fields: { text: [ *text("body.a"), *LINES ] } } ] }

    assert_equal Transform.run(flow, envelope(body), "slack").found.keys.sort, Transform.fields_in(flow).sort
  end

  private
    def found_by(*values, body:) = Transform.run(sending(*values), envelope({ a: 1, **body }), "slack").found
    def run_on(body, *parts) = Transform.run({ steps: [ { id: "s1", type: "send", fields: { text: parts } } ] }, envelope(body), "slack")
    def text(path) = [ { t: "value", value: { path:, fns: [] } } ]
    def envelope(body) = { body:, headers: { "x-other" => "1" }, event: { id: 1, received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }
end
