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
    "a rule that compares it" => [ checking("is", "octocat"), { "body.sender.login" => "rule" } ],
    "a rule that compares it with something else" => [ checking("is one of", "hubot, octobot"), { "body.sender.login" => "rule" } ],
    "a rule for larger numbers than it had" => [ checking("greater than", "5000", path: "body.number"), { "body.number" => "rule" } ],
    "a rule that asks whether it is there" => [ checking("is not empty"), {} ],
    "a rule that asks whether it is missing" => [ checking("is empty"), {} ],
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
    "code that asks whether it is there" => [ code("if (!body.sender) return null\nreturn { text: body.title }"), {} ],
    "code that compares it" => [ code("if (body.sender?.login !== 'octocat') return null\nreturn { text: body.title }"), { "body.sender.login" => "rule" } ],
    "code that skips when it is true" => [ code("if (body.sender?.admin) return null\nreturn { text: body.title }"), { "body.sender.admin" => "rule" } ],
    "code that looks it up in a table" => [ code("return { text: { octocat: 'Ana' }[body.sender?.login] }"), { "body.sender.login" => "text" } ],
    "code that looks it up, with something for the others" => [ code("return { text: { octocat: 'Ana' }[body.sender?.login] || 'Someone' }"), { "body.sender.login" => "rule" } ],
    "code that gives up on events without it" => [ code("if (body.sender?.login && body.sender.login !== 'octocat') return null\nreturn { text: body.title }"), {} ],
    "code that sends what Slack does not take" => [ code("return { blocks: [ { text: body.sender?.login } ] }"), {} ],
    "code that sends the whole body" => [ code("return { text: JSON.stringify(body) }"), {} ],
    "code that names it only in a comment" => [ code("// sender.login is the person\nreturn { text: body.title }"), {} ],
    "code that fails for another reason" => [ code("return { text: body.nothing.login }"), {} ]
  }.each do |case_name, (transform, missed)|
    test "what #{case_name} goes without" do
      assert_nil Transform.validate(transform, "slack")
      assert_equal missed, missed(transform, "slack")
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
        assert_equal({ "body.#{path}" => "text" }.slice("body.#{path.presence || "*"}"), Transform.missed(transform, [ [ EVENT, ORDER ] ], kind.to_s).sole)
      end
    end
  end

  test "each text of a step goes without its own fields" do
    flow = Transform.starter("github_issues")
    flow["steps"][0]["fields"] = { title: "total", body: "paid_at", labels: "tags", key: "customer.id", state: "note" }.transform_values { [ self.class.value("body.#{it}") ] }

    assert_equal %w[ total paid_at tags customer.id note ].to_h { [ "body.#{it}", "text" ] }, Transform.missed(flow, [ [ EVENT, ORDER ] ], "github_issues").sole
  end

  test "code that a flow became goes without the same fields" do
    { sending("By ", LOGIN) => "text", self.class.checking("is", "octocat") => "rule", self.class.checking("is not empty") => nil, self.class.text_with({ "fn" => "fallback", "value" => "someone" }) => nil }.each do |flow, how|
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
    ],
    "a value that moved into a list" => [ sending({ path: "body.data.object.ends" }), { "body.data.object.ends" => "body.data.object.items.*.ends" }, { "object.ends" => "object.items.0.ends" } ]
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
    "const { login } = body.sender" => "const { login } = body.actor",
    "body.pull_request.sender.login" => "body.pull_request.sender.login",
    "const { sender } = body; sender.login" => "const { sender } = body; sender.login",
    "body.sender.login_id" => "body.actor.login_id"
  }.each do |from, to|
    test "code that has #{from} gets #{to}" do
      assert_equal to, Transform.move({ mode: "javascript", code: from }, { "body.sender.login" => "body.actor.login" })["code"]
    end
  end

  test "code gets a longer path, an odd name and an item of a list" do
    moves = { "body.invoice.subscription" => "body.invoice.parent.details.subscription", "headers.x-event" => "headers.x-kind", "body.ends" => "body.items.*.ends" }
    code = "body.invoice.subscription + headers['x-event'] + body.ends"

    assert_equal 'body?.invoice?.parent?.details?.subscription + headers["x-kind"] + body?.items?.[0]?.ends', Transform.move({ mode: "javascript", code: }, moves)["code"]
  end

  test "the code that a flow became reads a field from its new place" do
    code = as_code(sending("By ", LOGIN, " of ", { path: "body.sender.length" }))
    moved = Transform.move(code, { "body.sender.login" => "body.actor.login", "body.sender.length" => "body.actor.length" })

    assert_equal code["code"].gsub("sender", "actor"), moved["code"]
  end

  private
    def missed(transform, kind)
      Transform.missed(transform, [ [ EVENT, LOST ] ], kind).sole
    end

    def as_code(flow)
      generated = Quickjs.eval_code("#{Transform::SOURCE};\n#{Transform.script("codegen")};\nPostieCodegen.generate(#{flow.to_json}, PostieEdges.edge('slack', ''))")
      { "mode" => "javascript", "code" => generated }
    end
end
