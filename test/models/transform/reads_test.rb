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
    { "mode" => "visual", "steps" => [ { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ rule ] }, *steps ] }
  end
  def self.route(op, right = nil, **cases)
    rule = { "value" => { "path" => "body.sender.login", "fns" => [] }, "op" => op, "right" => right }.compact
    { "mode" => "visual", "steps" => [ { "id" => "r1", "type" => "route", "cases" => [ { "id" => "c1", "label" => "", "match" => "all", "rules" => [ rule ], "steps" => cases[:steps] } ], "otherwise" => cases[:otherwise] } ] }
  end
  def self.each_commit(path)
    sending.tap { it["steps"][0]["fields"]["text"] = [ { "t" => "each", "list" => { "path" => "body.commits", "fns" => [] }, "sep" => "\n", "parts" => [ value(path) ] } ] }
  end
  def self.send_step(id, *parts) = sending(*parts)["steps"].first.merge("id" => id)
  def self.code(code) = { "mode" => "javascript", "code" => code }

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
    "a text behind a rule that stops this event" => [ checking("is", "closed", path: "body.action", steps: [ send_step("s1", LOGIN) ]), {} ],
    "a route with a Send for events without it" => [ route("is not empty", steps: [ send_step("s1", LOGIN) ], otherwise: [ send_step("s2", "Someone") ]), {} ],
    "a field of each item" => [ each_commit("message"), { "body.commits.*.message" => "text" } ],
    "a field of one item" => [ sending({ path: "body.commits.0.message" }), { "body.commits.*.message" => "text" } ],
    "the whole object" => [ sending({ path: "body.sender" }), { "body.sender" => "text" } ],
    "the value that keeps a thread of messages that it does not send" => [ checking("is", "closed", path: "body.action").merge("thread" => "body.number"), {} ],
    "the value that keeps a thread" => [ sending("Hello").merge("thread" => "body.number"), { "body.number" => "thread" } ],

    "code that writes undefined" => [ code("return { text: `By ${body.sender?.login}` }"), { "body.sender.login" => "text" } ],
    "code that writes nothing" => [ code("return { text: 'By ' + (body.sender?.login || '') + ', ' + body.title }"), { "body.sender.login" => "text" } ],
    "code that writes it twice" => [ code("return { text: `${body.sender?.login} and ${body.sender?.login}` }"), { "body.sender.login" => "text" } ],
    "code that fails without it" => [ code("return { text: body.sender.login }"), { "body.sender.login" => "text" } ],
    "code that writes the start of it" => [ code("return { text: `By ${body.sender?.login?.slice(0, 4).toUpperCase()}` }"), { "body.sender.login" => "text" } ],
    "code that formats a number" => [ code("return { text: `Paid ${(body.number / 100).toFixed(2)}` }"), { "body.number" => "text" } ],
    "code with a name for the object" => [ code("const { sender } = body\nreturn { text: `By ${sender.login}` }"), { "body.sender.login" => "text" } ],
    "code with a text for when it is missing" => [ code("return { text: `By ${body.sender?.login ?? 'someone'}` }"), {} ],
    "code that leaves out the words around it" => [ code("return { text: body.title + (body.sender ? ` by ${body.sender.login}` : '') }"), {} ],
    "code that leaves out the colon before it" => [ code("return { text: body.title + (body.sender ? `: ${body.sender.login}` : '') }"), {} ],
    "code that joins what is there" => [ code("return { text: [ body.title, body.sender?.login ].filter(Boolean).join(' ') }"), {} ],
    "code that joins whatever it gets" => [ code("return { text: [ body.title, body.sender?.login ].join(' ') }"), { "body.sender.login" => "text" } ],
    "code that asks whether it is there" => [ code("if (!body.sender) return null\nreturn { text: body.title }"), { "body.sender" => "rule" } ],
    "code that asks for the key" => [ code("if (!('sender' in body)) return null\nreturn { text: body.title }"), { "body.sender" => "rule" } ],
    "code that asks for the object, and reads a field of it" => [ code("if (!body.sender) return null\nreturn { text: `By ${body.sender.login}` }"), { "body.sender" => "rule", "body.sender.login" => "text" } ],
    "code that compares it" => [ code("if (body.sender?.login !== 'octocat') return null\nreturn { text: body.title }"), { "body.sender.login" => "unsure" } ],
    "code that skips when it is true" => [ code("if (body.sender?.admin) return null\nreturn { text: body.title }"), { "body.sender.admin" => "unsure" } ],
    "code that looks it up in a table" => [ code("return { text: { octocat: 'Ana' }[body.sender?.login] }"), { "body.sender.login" => "text" } ],
    "code that looks it up, with something for the others" => [ code("return { text: { octocat: 'Ana' }[body.sender?.login] || 'Someone' }"), { "body.sender.login" => "unsure" } ],
    "code that gives up on events without it" => [ code("if (body.sender?.login && body.sender.login !== 'octocat') return null\nreturn { text: body.title }"), {} ],
    "code that sends what Slack does not take" => [ code("return { blocks: [ { text: body.sender?.login } ] }"), {} ],
    "code that sends the whole body" => [ code("return { text: JSON.stringify(body) }"), {} ],
    "code that names it only in a comment" => [ code("// sender.login is the person\nreturn { text: body.title }"), {} ],
    "code that fails for another reason" => [ code("return { text: body.nothing.login }"), {} ]
  }.each do |case_name, (transform, missed)|
    test "what #{case_name} goes without" do
      assert_nil Transform.validate(transform, "slack")
      assert_equal missed, missed(transform, "slack", but: missed.keys)
    end
  end

  ORDER = { "body.customer" => { "name" => "Ana", "id" => 42 }, "body.customer.name" => "Ana", "body.customer.id" => 42, "body.total" => 2900, "body.paid_at" => "2026-12-19T09:00:00Z", "body.tags" => [ "new", "vip" ], "body.note" => nil }

  # What an output with more than one text in it goes without.
  {
    http: {
      "{ body: { person: body.customer?.name, n: 1 } }" => "customer.name",
      "{ body: { rows: [ [ 'Total', body.total ] ] } }" => "total",
      "{ body: JSON.stringify({ person: body.customer?.name, n: 1 }, null, 2) }" => "customer.name",
      "{ body: `data=${JSON.stringify({ customer: body.customer })}` }" => "customer",
      "{ body: { amount: body.total / 100 } }" => "total",
      "{ body: { paid_at: new Date(body.paid_at) } }" => "paid_at",
      "{ body: `Paid on ${new Date(body.paid_at).toDateString()}` }" => "paid_at",
      "{ body: { tags: body.tags ?? [] } }" => "tags",
      "{ body: { person: body.customer?.name ?? null } }" => "customer.name",
      "{ body: { note: body.note } }" => "note",
      "{ body: 1, headers: { 'x-customer': body.customer?.id } }" => "customer.id",
      "{ body: { person: body.customer?.name ?? 'someone' } }" => nil,
      "{ body: { n: 1, ...(body.customer && { person: body.customer.name }) } }" => nil,
      "{ body: JSON.stringify(body.customer ? { person: body.customer.name } : { n: 1 }) }" => nil,
      "{ body: { rows: [ body.total && { total: body.total }, { n: 1 } ].filter(Boolean) } }" => nil,
      "{ body: { ...body, n: 1 } }" => nil
    },
    github_issues: {
      "{ title: `Order of ${body.customer?.name}`, body: 'Paid' }" => "customer.name",
      "{ title: 'Order', body: 'Paid', key: body.customer?.id }" => "customer.id",
      "{ title: 'Order', body: 'Paid', labels: [ 'order', ...(body.tags ?? []) ] }" => nil
    },
    s3: {
      "{ body: { person: body.customer?.name }, key: 'a.json' }" => "customer.name",
      "{ body, key: `${body.customer?.id}/a.json` }" => "customer.id"
    }
  }.each do |kind, outputs|
    outputs.each do |output, path|
      test "#{kind} code that returns #{output} goes without #{path || "nothing"}" do
        transform = self.class.code("return #{output}")

        assert_nil Transform.validate(transform, kind.to_s)
        assert_equal({ "body.#{path}" => "text" }.slice("body.#{path.presence || "*"}"), missed(transform, kind.to_s, ORDER))
      end
    end
  end

  test "each text of a step goes without its own fields" do
    flow = Transform.starter("github_issues")
    flow["steps"][0]["fields"] = { title: "total", body: "paid_at", labels: "tags", key: "customer.id", state: "note" }.transform_values { [ self.class.value("body.#{it}") ] }

    assert_equal %w[ total paid_at tags customer.id note ].to_h { [ "body.#{it}", "text" ] }, missed(flow, "github_issues", ORDER)
  end

  test "code that a flow became goes without the same fields" do
    { sending("By ", LOGIN) => "text", self.class.checking("is", "octocat") => "unsure", self.class.checking("is not empty") => "rule", self.class.text_with({ "fn" => "fallback", "value" => "someone" }) => nil }.each do |flow, how|
      assert_equal({ "body.sender.login" => how }.compact, missed(as_code(flow), "slack"), flow)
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
    "a rule, the list and the item of a For each, a link and the thread" => [
      { mode: "visual", thread: "body.sender.id", steps: [
        { id: "f1", type: "filter", match: "all", rules: [ { value: { path: "body.sender.login", fns: [] }, op: "is", right: "a" } ] },
        { id: "s1", type: "send", fields: { text: [
          { t: "each", list: { path: "body.commits", fns: [] }, sep: "", parts: [ { t: "value", value: { path: "author.name", fns: [ { fn: "link", url: { path: "url", fns: [] } } ] } } ] },
          { t: "value", value: { path: "body.commits.1.author.name", fns: [] } } ] } } ] },
      { "body.sender.login" => "body.actor.login", "body.sender.id" => "body.actor.id", "body.commits" => "body.changes", "body.commits.*.author.name" => "body.changes.*.committer.name", "body.commits.*.url" => "body.changes.*.link" },
      { "body.sender.login" => "body.actor.login", "body.sender.id" => "body.actor.id", "body.commits.1.author.name" => "body.changes.1.committer.name", "body.commits" => "body.changes", "author.name" => "committer.name", '"url","fns"' => '"link","fns"' }
    ]
  }.each do |case_name, (flow, moves, words)|
    test "#{case_name} move" do
      expected = words.reduce(flow.to_json) { |json, (from, to)| json.gsub(from, to) }

      assert_equal JSON.parse(expected), Transform.move(flow, moves)
    end
  end

  {
    "body.sender.login" => "body.actor.login",
    "body?.sender?.login ?? 'x'" => "body?.actor?.login ?? 'x'",
    'body["sender"]["login"]' => "body.actor.login",
    "const { login } = body.sender" => "const { login } = body.sender",
    "body.pull_request.sender.login" => "body.pull_request.sender.login",
    "const { sender } = body; sender.login" => "const { sender } = body; sender.login",
    "body.sender.login_id" => "body.sender.login_id"
  }.each do |from, to|
    test "code that has #{from} gets #{to}" do
      assert_equal to, Transform.move({ mode: "javascript", code: from }, { "body.sender.login" => "body.actor.login" })["code"]
    end
  end

  test "code gets a longer path and an odd name" do
    moves = { "body.invoice.subscription" => "body.invoice.parent.details.subscription", "headers.x-event" => "headers.x-kind" }

    assert_equal 'body?.invoice?.parent?.details?.subscription + headers["x-kind"]', Transform.move({ mode: "javascript", code: "body.invoice.subscription + headers['x-event']" }, moves)["code"]
  end

  test "code reads an object from its new place as well, next to its fields" do
    moves = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login" }

    assert_equal "if (!body.actor) return null\nconst { id } = body.actor\nreturn { text: body.actor.login }",
      Transform.move({ mode: "javascript", code: "if (!body.sender) return null\nconst { id } = body.sender\nreturn { text: body.sender.login }" }, moves)["code"]
  end

  # The sender of EVENT is in its actor now, so nobody has to guess who it was.
  test "a message does not miss a field in an event that it would have left out anyway" do
    moves = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login" }

    { "octocat" => "rule", "hubot" => nil }.each do |right, how|
      assert_equal({ "body.sender.login" => how }.compact, missed(self.class.checking("is", right), "slack", moves:), right)
      code = self.class.code("if (body.sender?.login !== '#{right}') return null\nreturn { text: body.title }")
      assert_equal({ "body.sender.login" => how }.compact, missed(code, "slack", moves:), right)
    end
  end

  MOVES = { "body.sender" => "body.actor", "body.sender.login" => "body.actor.login", "body.commits.*.message" => "body.commits.*.title" }
  GUARDED = "if (!body.sender) return null\nreturn { text: `By ${body.sender.login}` }"

  # What a message does for an event of the new shape, next to what GUARDED did for the old one.
  {
    "the same from the new place" => [ GUARDED.gsub("sender", "actor"), { now: "send", before: "send", same: true, blank: false } ],
    "nothing, since it still asks for the object" => [ "if (!body.sender) return null\nreturn { text: `By ${body.actor.login}` }", { now: "skip", before: "send", same: false, blank: false } ],
    "a blank" => [ "return { text: `By ${body.actor.name}` }", { now: "send", before: "send", same: false, blank: true } ],
    "a message of its own" => [ "return { text: body.title }", { now: "send", before: "send", same: false, blank: false } ],
    "a blank that the code fills with an empty text" => [ "return { text: `By ${body.sender?.login || ''}` }", { now: "send", before: "send", same: false, blank: true } ],
    "an error" => [ "return { text: body.sender.login }", { now: "error", before: "send", same: false, blank: false } ]
  }.each do |outcome, (code, expected)|
    test "a message next to the one before sends #{outcome}" do
      assert_equal expected, compare(self.class.code(code), self.class.code(GUARDED), EVENT, old: false)
    end
  end

  test "a message that lost two fields at once has a blank" do
    both = self.class.code("return { text: `${body.sender?.login || ''} <${body.sender?.url || ''}>` }")

    assert compare(both, both, EVENT, old: false)[:blank]
  end

  test "a flow with a text for when the field is empty has a blank only when that text is empty" do
    { "someone" => false, "" => true }.each do |value, blank|
      assert_equal blank, compare(self.class.text_with({ "fn" => "fallback", "value" => value }), sending("By ", LOGIN), EVENT, old: false)[:blank], value
    end
  end

  test "an event from before goes through the new message in its new shape" do
    event = EVENT.deep_merge(body: { sender: { login: "hubot" }, commits: [ { id: "a1", message: "Fix it" }, { id: "b2" } ] }).tap { it[:body] = it[:body].except(:actor) }
    flow = self.class.each_commit("message").tap { it["steps"][0]["fields"]["text"].push({ "t" => "text", "text" => " by " }, self.class.value("body.sender.login")) }

    assert compare(Transform.move(flow, MOVES), flow, event, old: true)[:same]
    assert compare(flow, flow, event, old: true)[:blank]
  end

  test "the code that a flow became reads a field from its new place" do
    code = as_code(sending("By ", LOGIN, " of ", { path: "body.sender.length" }))
    moved = Transform.move(code, { "body.sender.login" => "body.actor.login", "body.sender.length" => "body.actor.length" })

    assert_equal code["code"].gsub("sender", "actor"), moved["code"]
  end

  private
    # Without the objects around a field that the message misses, which it then misses as well, but for those in `but`.
    def missed(transform, kind, lost = LOST, moves: {}, but: [])
      Transform.missed(transform, [ [ EVENT, lost, moves ] ], kind).sole.then do |found|
        found.reject { |outer, _| but.exclude?(outer) && found.keys.any? { it.start_with?("#{outer}.") } }
      end
    end

    def compare(transform, earlier, event, old:)
      Transform.compare(transform, { kind: "slack", transform: earlier }, [ [ event, old, LOST, MOVES ] ], "slack").sole
    end

    def as_code(flow)
      generated = Quickjs.eval_code("#{Transform::SOURCE};\n#{Transform.script("codegen")};\nPostieCodegen.generate(#{flow.to_json}, PostieEdges.edge('slack', ''))")
      { "mode" => "javascript", "code" => generated }
    end
end
