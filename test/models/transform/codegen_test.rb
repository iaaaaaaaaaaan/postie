require "test_helper"

# A flow and the code that it becomes send the same for every event.
class Transform::CodegenTest < ActiveSupport::TestCase
  TEXTS = [ "", "opened", "a,b", "5", "true", "Fix `a` ${b} \\ \"c\" 'd'\n<!here> & é 🎉👩‍👩‍👧", " \r\n Fix the total \r\n\nIt was a cent off.", "2026-12-11T09:30:00+0900", "2026-12-11", "{\"a\":1}", "🎉🎉🎉🎉", "Infinity", "https://example.com/a?b=1" ]
  VALUES = [ *TEXTS, 0, 5, -1.5, 1_781_000_000, 1_781_000_000_000, 1e400, true, false, nil, [], {}, [ "a", "5", 5, nil ], [ { "name" => "x", "url" => "https://example.com/1", "tags" => [ "t", "🎉" ] }, "opened", nil ], { "name" => "o", "0" => "zero", "length" => 9 } ]
  PATHS = [ "body", "body.a", "body.b", "body.list", "body.list.0", "body.list.0.name", "body.a.length", "body.constructor.name", "body.a b", "headers.x-kind", "event.id", "event.received_at", "source.name", "nothing.here", "" ]
  FORMATS = [
    { fn: "first", n: 3 }, { fn: "first", n: "0" }, { fn: "line" }, { fn: "after", find: "e" }, { fn: "after", find: "" }, { fn: "before", find: "`" }, { fn: "replace", find: "e", with: "$&\\" }, { fn: "replace", find: "", with: "a" },
    { fn: "upper" }, { fn: "lower" }, { fn: "count" }, { fn: "fallback", value: "none" }, { fn: "fallback", value: "" }, { fn: "date", style: "datetime" }, { fn: "date", style: "date" }, { fn: "date", style: "relative" }
  ]
  LINK_FORMATS = [ { fn: "link", url: { path: "body.url", fns: [] } }, { fn: "link", url: { path: "url", fns: [ { fn: "lower" } ] }, text: "View \"it\"" } ]
  SLACK_FORMATS = [ { fn: "localTime" }, { fn: "person" }, *LINK_FORMATS ]
  KINDS = { "slack" => SLACK_FORMATS, "http" => [], "discord" => SLACK_FORMATS, "telegram" => SLACK_FORMATS, "teams" => LINK_FORMATS, "mattermost" => [ { fn: "person" }, *LINK_FORMATS ], "mail" => LINK_FORMATS }
  PEOPLE = [ { email: "a@example.com", github: "opened", slack: "U01", discord: "80351110224678912", telegram: "531027746", mattermost: "o.p" } ]
  OPS = [ "is", "is not", "is one of", "contains", "starts with", "ends with", "greater than", "less than", "is empty", "is not empty", "is true", "is false" ]

  test "a flow of every kind of step reads well as code" do
    flow = { mode: "visual", steps: [
      { id: "s1", type: "filter", match: "any", rules: [ { value: { path: "body.draft", fns: [] }, op: "is false" }, { value: { path: "body.labels", fns: [] }, op: "contains", right: "urgent" } ] },
      { id: "s2", type: "route", otherwise: [], cases: [
        { id: "c1", label: "Opened", match: "all", rules: [ { value: { path: "body.action", fns: [] }, op: "is", right: "opened" } ], steps: [
          { id: "s3", type: "send", fields: { text: [ { t: "token", token: "here" }, { t: "text", text: " by " }, { t: "value", value: { path: "body.user.login", fns: [ { fn: "upper" } ] } } ] } }
        ] }
      ] }
    ] }

    assert_equal <<~JS, generate(flow, "slack")
      if (!(body?.draft === false || contains(body?.labels, "urgent"))) return null
      // Opened
      if (body?.action === "opened") {
        return { text: `${slack.mention("here")} by ${text(body?.user?.login).toUpperCase()}` }
      }
      return null

      // Helpers
      function text(value) {
        if (value == null) return ""
        return typeof value === "object" ? JSON.stringify(value) : String(value)
      }
      function contains(value, part) {
        return Array.isArray(value) ? value.some((item) => text(item) === part) : text(value).includes(part)
      }
    JS
  end

  test "the starter of an endpoint is the body as code" do
    assert_match(/\Areturn \{ body: text\(body\) \}\n/, generate(Transform.starter("http"), "http"))
  end

  test "every rule and every format reads every value the same as a step and as code" do
    ends = [ { id: "s9", type: "send", fields: { text: [ { t: "text", text: "yes" } ] } } ]
    rules = OPS.product(TEXTS + [ "a, opened, 5", "[]" ]).map { |op, right| { op:, right: }.then { op.match?(/empty|true|false/) ? it.except(:right) : it } }.uniq
    flows = rules.map { |rule| { mode: "visual", steps: [ { id: "s1", type: "filter", match: "all", rules: [ { value: { path: "body", fns: [] }, **rule } ] }, *ends ] } }
    flows += (FORMATS + SLACK_FORMATS).map { |format| { mode: "visual", steps: [ { id: "s1", type: "send", fields: { text: [ { t: "text", text: "-" }, { t: "value", value: { path: "body", fns: [ format ] } } ] } } ] } }
    dates = [ 20, 100, 2_000, 5_000, 80_000, 900_000, -100 ].map { Time.utc(2026, 12, 11, 9, 37).to_i - it }

    differences = flows.each_slice(40).flat_map { |some| evaluate(<<~JS) }
      #{some.to_json}.flatMap((flow) => {
        const code = PostieCodegen.generate(flow, PostieEdges.edge("slack", ""))
        return JSON.parse(#{json(VALUES + dates).to_json}).flatMap((body) => {
          const input = { body, headers: {}, event: { received_at: "2026-12-11T09:37:00.000Z" }, source: {} }
          const [ steps, written ] = [ flow, { mode: "javascript", code } ].map((transform) => {
            const { status, payload, message } = PostieEdges.deliver("slack", transform, input, "0123456789abcdef")
            return JSON.stringify({ status, payload, message })
          })
          return steps === written ? [] : [ { body, steps, written, code } ]
        })
      })
    JS

    assert_empty differences, differences.first.inspect
  end

  test "700 flows send the same as steps and as code" do
    random = Random.new(20261219)
    outcomes = Hash.new(0)

    700.times do |n|
      kind = KINDS.keys[n % KINDS.size]
      flow = flow_from(random, kind)
      envelope = envelope_from(random)
      code = generate(flow, kind)
      steps, written = compare(flow, code, envelope, kind)

      assert_equal steps, written, "#{JSON.pretty_generate(flow)}\n#{code}\n#{envelope.to_json}"
      outcomes[steps["status"]] += 1
    end

    assert outcomes.values_at("send", "skip").all? { it > 50 }, "The flows are too much alike: #{outcomes}"
  end

  private
    def source
      @source ||= [ Transform::SOURCE, Transform::CODE, Transform.script("codegen") ].join(";\n")
    end

    def evaluate(code)
      code = "(() => { try { return JSON.stringify(#{code}) } catch (error) { return JSON.stringify({ error: String(error) + error.stack }) } })()"
      JSON.parse(Transform::Engine.new(source:, time_limit: 1000, memory_limit: 64.megabytes).evaluate(code).fetch(:json)).tap do |result|
        flunk result["error"] if result.is_a?(Hash) && result.key?("error")
      end
    end

    def generate(flow, kind)
      evaluate("PostieCodegen.generate(#{flow.to_json}, PostieEdges.edge(#{kind.to_json}, ''))")
    end

    def compare(flow, code, envelope, kind)
      evaluate(<<~JS)
        [ #{flow.to_json}, { mode: "javascript", code: #{code.to_json} } ].map((transform) => {
          const { status, payload, message } = PostieEdges.deliver(#{kind.to_json}, transform, JSON.parse(#{json(envelope).to_json}), "0123456789abcdef", { people: #{PEOPLE.to_json} })
          return { status, payload, message }
        })
      JS
    end

    # A number too large for JavaScript is JSON too. The text "Infinity" stays text.
    def json(value)
      JSON.generate(value, allow_nan: true).gsub(/(?<!")\bInfinity\b(?!")/, "1e400")
    end

    def envelope_from(random)
      value = -> { VALUES.sample(random:) }
      {
        body: random.rand(8).zero? ? value.call : { "a" => value.call, "b" => value.call, "a b" => value.call, "list" => [ VALUES.last(3).sample(random:), value.call ].sample(random:), "url" => "https://example.com/A|b>" },
        headers: { "x-kind" => TEXTS.sample(random:) }, event: { id: 7, url: "https://postie.example.com/events/7", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" }
      }
    end

    def flow_from(random, kind)
      id = 0
      one = -> { "n#{id += 1}" }
      value = ->(paths, own) do
        fns = Array.new(random.rand(3)) { FORMATS.sample(random:) }
        fns << KINDS[kind].sample(random:) if own && KINDS[kind].any? && random.rand(3).zero?
        { path: paths.sample(random:), fns: }
      end
      rule = -> { OPS.sample(random:).then { |op| { value: value.call(PATHS, false), op:, right: (TEXTS + [ "a, opened" ]).sample(random:) }.then { op.match?(/empty|true|false/) ? it.except(:right) : it } } }
      rules = -> { Array.new(random.rand(3)) { rule.call } }
      parts = ->(paths, depth) do
        Array.new(random.rand(4)) do
          case random.rand(depth < 2 ? 4 : 3)
          when 0 then { t: "text", text: TEXTS.sample(random:) }
          when 1, 2 then { t: "value", value: value.call(paths, true) }
          else { t: "each", list: value.call(depth.zero? ? PATHS : [ "", "tags", "name" ], false), sep: [ "\n", ", ", "" ].sample(random:), most: [ nil, 1, 3 ].sample(random:), parts: parts.call([ "", "name", "url", "tags", "0" ], depth + 1) }.compact
          end
        end.then { |list| kind == "slack" && depth.zero? && random.rand(4).zero? ? list << { t: "token", token: "here" } : list }
      end
      heading = { "teams" => :title, "mail" => :subject }[kind]
      send = -> do
        fields = { (kind == "http" ? :body : :text) => [ { t: "text", text: "-" }, *parts.call(PATHS, 0) ] }
        fields[heading] = parts.call(PATHS, 0) if heading && random.rand(2).zero?
        { id: one.call, type: "send", fields: }
      end
      filter = -> { { id: one.call, type: "filter", match: %w[ all any ].sample(random:), rules: rules.call } }
      branch = -> { [ (filter.call if random.rand(3).zero?), (send.call if random.rand(5).positive?) ].compact }
      route = -> { { id: one.call, type: "route", cases: Array.new(random.rand(3)) { { id: one.call, label: "a\nb", match: %w[ all any ].sample(random:), rules: rules.call, steps: branch.call } }, otherwise: branch.call } }

      { mode: "visual", steps: [ (filter.call if random.rand(3).zero?), random.rand(2).zero? ? send.call : route.call ].compact }
    end
end
