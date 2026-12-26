require "test_helper"

class Transform::ReadsTest < ActiveSupport::TestCase
  EVENT = {
    body: { action: "opened", commits: [ { id: "a1" }, { id: "b2" } ], actor: { login: "octocat" }, title: "Fix it", tags: [] },
    headers: { "x-github-event" => "push" }, event: { id: 1, url: "http://localhost/events/1", received_at: "2026-12-19T09:00:00.000Z" }, source: { name: "GitHub" }
  }
  SENDER = { "login" => "octocat", "url" => "https://github.com/octocat", "id" => 583231, "admin" => true }
  LOST = { "body.sender" => SENDER, **SENDER.transform_keys { "body.sender.#{it}" }, "body.commits.*.message" => "Add a parser", "body.number" => 1347 }

  LOGIN = { path: "body.sender.login" }

  def self.text_with(*fns) = sending("By ").tap { it["steps"][0]["fields"]["text"] << value("body.sender.login", *fns) }
  def self.value(path, *fns) = { "t" => "value", "value" => { "path" => path, "fns" => fns } }
  def self.checking(op, right = nil, path: "body.sender.login", steps: sending("Hello")["steps"])
    rule = { "value" => { "path" => path, "fns" => [] }, "op" => op, "right" => right }.compact
    { "steps" => [ { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ rule ] }, *steps ] }
  end
  def self.route(op, right = nil, **cases)
    rule = { "value" => { "path" => "body.sender.login", "fns" => [] }, "op" => op, "right" => right }.compact
    { "steps" => [ { "id" => "r1", "type" => "route", "cases" => [ { "id" => "c1", "label" => "", "match" => "all", "rules" => [ rule ], "steps" => cases[:steps] } ], "otherwise" => cases[:otherwise] } ] }
  end
  def self.each_commit(path)
    sending.tap { it["steps"][0]["fields"]["text"] = [ { "t" => "each", "list" => { "path" => "body.commits", "fns" => [] }, "sep" => "\n", "parts" => [ value(path) ] } ] }
  end
  def self.send_step(id, *parts) = sending(*parts)["steps"].first.merge("id" => id)

  {
    "a value in the text" => [ sending("By ", LOGIN), { "body.sender.login" => "text" } ],
    "a message without the field" => [ sending("By ", { path: "body.actor.login" }), {} ],
    "a value with a text for when it is empty" => [ text_with({ "fn" => "fallback", "value" => "someone" }), {} ],
    "a value in upper case" => [ text_with({ "fn" => "upper" }), { "body.sender.login" => "text" } ],
    "the URL of a link" => [ sending("By ").tap { it["steps"][0]["fields"]["text"] << value("body.title", { "fn" => "link", "url" => { "path" => "body.sender.url", "fns" => [] } }) }, { "body.sender.url" => "text" } ],
    "a rule that compares it" => [ checking("is", "octocat"), { "body.sender.login" => "unsure" } ],
    "a rule that compares it with something else" => [ checking("is one of", "hubot, octobot"), { "body.sender.login" => "unsure" } ],
    "a rule for larger numbers than it had" => [ checking("greater than", "5000", path: "body.number"), { "body.number" => "unsure" } ],
    "a rule that asks whether it is there" => [ checking("is not empty"), { "body.sender.login" => "rule" } ],
    "a rule that asks whether it is missing" => [ checking("is empty"), { "body.sender.login" => "rule" } ],
    "a rule about another field of the same object" => [ checking("is not empty", path: "body.sender.url", steps: [ send_step("s1", "By ", LOGIN) ]), { "body.sender.url" => "rule", "body.sender.login" => "text" } ],
    "a rule about the whole object" => [ checking("is not empty", path: "body.sender", steps: [ send_step("s1", "By ", LOGIN) ]), { "body.sender" => "rule", "body.sender.login" => "text" } ],
    "two rules that each stop it" => [ checking("is not empty", steps: checking("is not empty", path: "body.number")["steps"].each { it["id"] += "2" }), { "body.sender.login" => "rule", "body.number" => "rule" } ],
    "a rule and the text behind it" => [ checking("is not", "bot", steps: [ send_step("s1", "By ", LOGIN) ]), { "body.sender.login" => "text" } ],
    "a rule before a text that is always empty" => [ checking("is not empty", steps: [ send_step("s1", { path: "body.nothing" }) ]), {} ],
    "a text behind a rule that stops this event" => [ checking("is", "closed", path: "body.action", steps: [ send_step("s1", LOGIN) ]), {} ],
    "a route with a Send for events without it" => [ route("is not empty", steps: [ send_step("s1", LOGIN) ], otherwise: [ send_step("s2", "Someone") ]), {} ],
    "a field of each item" => [ each_commit("message"), { "body.commits.*.message" => "text" } ],
    "a field of one item" => [ sending({ path: "body.commits.0.message" }), { "body.commits.*.message" => "text" } ],
    "the whole object" => [ sending({ path: "body.sender" }), { "body.sender" => "text" } ]
  }.each do |case_name, (transform, missed)|
    test "what #{case_name} goes without" do
      assert_nil Transform.validate(transform, "slack")
      assert_equal missed, missed(transform, "slack", but: missed.keys)
    end
  end

  test "a flow of any kind of destination reads a field from its new place" do
    Destination.kinds.map(&:kind).each do |kind|
      flow = Transform.starter(kind)
      flow["steps"][0]["fields"].each_value { it << self.class.value("body.sender.login") }

      assert_equal({ "body.sender.login" => "text" }, missed(flow, kind), kind)
      moved = Transform.move(flow, { "body.sender.login" => "body.actor.login" })
      assert_empty missed(moved, kind), kind
      assert_equal flow.to_json.gsub("body.sender.login", "body.actor.login"), moved.to_json
    end
  end

  {
    "a rule, the list and the item of a For each, and a link" => [
      { steps: [
        { id: "f1", type: "filter", match: "all", rules: [ { value: { path: "body.sender.login", fns: [] }, op: "is", right: "a" } ] },
        { id: "s1", type: "send", fields: { text: [
          { t: "each", list: { path: "body.commits", fns: [] }, sep: "", parts: [ { t: "value", value: { path: "author.name", fns: [ { fn: "link", url: { path: "url", fns: [] } } ] } } ] },
          { t: "value", value: { path: "body.commits.1.author.name", fns: [] } } ] } } ] },
      { "body.sender.login" => "body.actor.login", "body.commits" => "body.changes", "body.commits.*.author.name" => "body.changes.*.committer.name", "body.commits.*.url" => "body.changes.*.link" },
      { "body.sender.login" => "body.actor.login", "body.commits.1.author.name" => "body.changes.1.committer.name", "body.commits" => "body.changes", "author.name" => "committer.name", '"url","fns"' => '"link","fns"' }
    ]
  }.each do |case_name, (flow, moves, words)|
    test "#{case_name} move" do
      expected = words.reduce(flow.to_json) { |json, (from, to)| json.gsub(from, to) }

      assert_equal JSON.parse(expected), Transform.move(flow, moves)
    end
  end

  # The sender of EVENT is in its actor now, so nobody has to guess who it was.
  test "a message does not miss a field in an event that it would have left out anyway" do
    moves = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login" }

    { "octocat" => "rule", "hubot" => nil }.each do |right, how|
      assert_equal({ "body.sender.login" => how }.compact, missed(self.class.checking("is", right), "slack", moves:), right)
    end
  end

  MOVES = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login", "body.commits.*.message" => "body.commits.*.title" }
  GUARDED = checking("is not empty", path: "body.sender", steps: [ send_step("s1", "By ", LOGIN) ])

  # What a message does for an event of the new shape, next to what GUARDED did for the old one.
  {
    "the same from the new place" => [ JSON.parse(GUARDED.to_json.gsub("sender", "actor")), { now: "send", before: "send", same: true, blank: false } ],
    "nothing, since it still asks for the object" => [ checking("is not empty", path: "body.sender", steps: [ send_step("s1", "By ", { path: "body.actor.login" }) ]), { now: "skip", before: "send", same: false, blank: false } ],
    "a blank" => [ sending("By ", { path: "body.actor.name" }), { now: "send", before: "send", same: false, blank: true } ],
    "a message of its own" => [ sending({ path: "body.title" }), { now: "send", before: "send", same: false, blank: false } ],
    "an error" => [ sending(LOGIN), { now: "error", before: "send", same: false, blank: false } ]
  }.each do |outcome, (flow, expected)|
    test "a message next to the one before sends #{outcome}" do
      assert_equal expected, compare(flow, GUARDED, EVENT, old: false)
    end
  end

  test "a flow with a text for when the field is empty has a blank only when that text is empty" do
    { "someone" => false, "" => true }.each do |value, blank|
      assert_equal blank, compare(self.class.text_with({ "fn" => "fallback", "value" => value }), sending("By ", LOGIN), EVENT, old: false)[:blank], value
    end
  end

  # No item is there to have an empty value, so the text alone tells.
  test "a list that is gone leaves a blank where its items were, but not in a message that leaves out the words before it too" do
    event, commits = EVENT.merge(body: EVENT[:body].except(:commits)), [ { "id" => "a1", "message" => "Add a parser" }, { "id" => "b2", "message" => "Fix it" } ]
    lines = self.class.each_commit("message")
    lines["steps"][0]["fields"]["text"].unshift({ "t" => "text", "text" => "Pushed: " })
    after_save = ->(flow) { Transform.compare(flow, { kind: "slack", transform: lines }, [ [ event, false, { "body.commits" => commits, "body.commits.*.message" => "Fix it" }, {} ] ], "slack").sole[:blank] }

    assert after_save.call(lines)
    assert_not after_save.call(sending("Pushed"))
  end

  test "an event from before goes through the new message in its new shape" do
    event = EVENT.deep_merge(body: { sender: { login: "hubot" }, commits: [ { id: "a1", message: "Fix it" }, { id: "b2" } ] }).tap { it[:body] = it[:body].except(:actor) }
    flow = self.class.each_commit("message").tap { it["steps"][0]["fields"]["text"].push({ "t" => "text", "text" => " by " }, self.class.value("body.sender.login")) }

    assert compare(Transform.move(flow, MOVES), flow, event, old: true)[:same]
    assert compare(flow, flow, event, old: true)[:blank]
  end

  private
    # Without the objects around a field that the message misses, which it then misses as well, but for those in `but`.
    def missed(transform, kind, moves: {}, but: [])
      Transform.missed(transform, [ [ EVENT, LOST, moves ] ], kind).sole.then do |found|
        found.reject { |outer, _| but.exclude?(outer) && found.keys.any? { it.start_with?("#{outer}.") } }
      end
    end

    def compare(transform, earlier, event, old:)
      Transform.compare(transform, { kind: "slack", transform: earlier }, [ [ event, old, LOST, MOVES ] ], "slack").sole
    end
end
