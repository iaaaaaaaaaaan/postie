require "test_helper"

# The flow as the editor holds it, in app/javascript/editor/model.js.
class Transform::ModelTest < ActiveSupport::TestCase
  EVENTS = JSON.parse(Rails.root.join("test/fixtures/files/github_events.json").read)
  KINDS = Destination.kinds.map(&:kind)

  setup do
    @vm = Quickjs::VM.new(features: [ Quickjs::POLYFILL_CRYPTO ], timeout_msec: 10_000)
    @vm.eval_code(Transform::SOURCE)
    @vm.import(%w[ NONCE normalize compact convert called nextId listed valuesIn fieldsOf ], from: Rails.root.join("app/javascript/editor/model.js").read)
    @vm.eval_code("const { destinations, deliver } = PostieEdges")
  end

  test "a flow says the same in the editor, which has a text around each field, as when postie sends it" do
    %w[ t2 t3 t4 t5 ].each do |name|
      flow = JSON.parse(file_fixture("flows/#{name}.json").read)
      sent = Transform.run_all(flow, EVENTS, "slack").map { |outcome| outcome.is_a?(Transform::Skipped) ? [ "skip", nil ] : [ "send", outcome.payload ] }

      assert_equal flow, js("compact(normalize(#{flow.to_json}, destinations.slack))"), name
      assert_equal sent, js(<<~JS), name
        (() => {
          const flow = normalize(#{flow.to_json}, destinations.slack)
          return #{EVENTS.to_json}.map((event) => deliver("slack", flow, event, NONCE, { people: [], preview: true })).map(({ status, payload }) => [ status, payload ?? null ])
        })()
      JS
    end
  end

  test "a flow for any kind of destination becomes one that any other kind takes" do
    formats = [ { fn: "person" }, { fn: "localTime" }, { fn: "link", url: { path: "event.url", fns: [] } } ]
    KINDS.each do |from|
      # Each field has whatever formats and mentions the kind has, and so has a rule.
      flow = js(<<~JS)
        (() => {
          const { fns, tokens, fields } = destinations.#{from}, formats = #{formats.to_json}.filter(({ fn }) => fns[fn])
          const values = [ [], ...formats.map((format) => [ format ]) ].map((more) => ({ t: "value", value: { path: "body.title", fns: [ { fn: "first", n: 7 }, ...more ] } }))
          const list = { t: "each", list: { path: "body.commits", fns: [] }, sep: ", ", parts: values }
          const text = [ ...values, ...Object.keys(tokens).map((token) => ({ t: "token", token })), list ]
          const filter = { id: "f1", type: "filter", match: "all", rules: values.map(({ value }) => ({ value, op: "is not empty" })) }
          return { mode: "visual", steps: [ filter, { id: "s1", type: "send", fields: Object.fromEntries(fields.filter((field) => !field.code).map(({ name }) => [ name, text ])) } ] }
        })()
      JS
      assert_nil Transform.validate(flow, from), from

      KINDS.each { |to| assert_nil Transform.validate(moved(flow, from, to)[:flow], to), "#{from} to #{to}" }
    end
  end

  test "a flow that moves to another tracker keeps every field that both have" do
    fields = { title: "reason", body: "status", key: "dispute", state: "state" }.transform_values { |path| [ { t: "value", value: { path: "body.#{path}", fns: [] } } ] }
    flow = { mode: "visual", steps: [ { id: "s1", type: "send", fields: { **fields, labels: [ { t: "text", text: "billing" } ] } } ] }

    assert_equal({ mode: "visual", steps: [ { id: "s1", type: "send", fields: } ] }.as_json, moved(flow, "github_issues", "linear")[:flow])
  end

  test "a flow that moves takes along its title, and what the new kind has no place for goes into the text or away" do
    title, text = [ { "t" => "value", "value" => { "path" => "body.title", "fns" => [] } } ], [ { "t" => "text", "text" => "Merged" } ]
    mail = sending.tap { it["steps"][0]["fields"] = { "subject" => title, "text" => text } }
    assert_equal({ "title" => title, "text" => text }, fields_of(moved(mail, "mail", "teams")))
    assert_equal({ "text" => [ *title, { "t" => "text", "text" => "\nMerged" } ] }, fields_of(moved(mail, "mail", "discord")))

    # In the editor, a text starts and ends with words, which can be none.
    { [ "Pushed ", " by someone" ] => "Pushed by someone", [ "", " Pushed" ] => "Pushed", [ "Pushed ", ", at last" ] => "Pushed, at last", [ "Pushed ", "" ] => "Pushed" }.each do |(before, after), left|
      flow = sending.tap { it["steps"][0]["fields"]["text"] = [ { "t" => "text", "text" => before }, { "t" => "token", "token" => "here" }, { "t" => "text", "text" => after } ] }
      result = moved(flow, "slack", "discord")

      assert_equal [ { "text" => [ { "t" => "text", "text" => left } ] }, [ "@here" ] ], [ fields_of(result), result[:lost] ]
    end
  end

  test "the value that a rule had before its check took none goes with the draft, and is not saved" do
    flow = { mode: "visual", steps: [ { id: "s1", type: "route", cases: [ { id: "c1", match: "all", rules: [ { value: { path: "body.ref", fns: [] }, op: "is empty", was: "main" } ], steps: [] } ], otherwise: [] } ] }
    kept = ->(expression) { js("(#{expression}).steps[0].cases[0].rules[0].was ?? null") }

    assert_equal "main", kept.call("convert(#{flow.to_json}, destinations.slack, destinations.http).flow")
    assert_nil kept.call("compact(#{flow.to_json})")
  end

  test "a call that a person typed is one where it stands as a word of its own, and nowhere in code" do
    [ "@here", "Done @here", "Done\n@here!", "(@here)", "*@here*", "@hereя", "`a` @here", "@here, @hereby" ].each { |text| assert_equal [ "@here" ], calls_in(text), text }
    [ "mina@here.example.com", "@hereby", "@here-1", "`@here`", "`say @here", "```\n@here", "<https://example.com|@here>" ].each { |text| assert_empty calls_in(text), text }
    assert_empty calls_in("@here", { t: "value", value: { path: "body.user", fns: [] } }), "right behind a field, it can be an address"
    assert_equal [ "@here" ], calls_in(" @here", { t: "value", value: { path: "body.user", fns: [] } })
  end

  test "a call is saved for the one text in which a person typed it, and goes away with a kind that has none" do
    flow = sending.tap { it["steps"][0]["fields"]["text"] = [ { t: "text", text: "Old @here " }, { t: "value", value: { path: "body.ref", fns: [] } }, typed("New @here now") ] }
    saved = js("compact(#{flow.to_json})")["steps"][0]["fields"]["text"]

    assert_equal [ "Old @here ", nil, "New ", nil, " now" ], saved.map { it["text"] }
    assert_equal [ { "t" => "token", "token" => "here" } ], saved.select { it["t"] == "token" }
    assert_nil Transform.validate(js("compact(#{flow.to_json})"), "slack")
    assert_equal [ "@here" ], moved(flow, "slack", "discord")[:lost]
  end

  test "the values of a rule read back as they are, whatever is in them" do
    { %w[ a b ] => "a, b", [ "Doe, Jane", "Smith" ] => '"Doe, Jane", Smith', [ '5" pipe', '"a, b" or c' ] => %(5" pipe, """a, b"" or c"), [ "", " a", "b\nc" ] => %("", " a", "b\nc") }.each do |values, text|
      assert_equal [ text, values ], [ js("listed(#{values.to_json})"), js("valuesIn(#{text.to_json})") ]
    end
    assert_equal %w[ a b c "d ], js("valuesIn(#{"a,\n b\n\nc , , \"d,".to_json})"), "a person can write one on each line, and stop in the middle"
  end

  test "a person can pick each field of a large event, such as a pull request with more than 500" do
    body = { pull_request: (1..526).to_h { [ "field_#{it}", {} ] }, sender: { login: "octocat" } }

    assert_equal "body.sender.login", js("fieldsOf(#{body.to_json}, 'body').at(-1).path")
  end

  test "a new step or case gets an id that no other has" do
    message = ->(id) { { id:, type: "send", fields: {} } }
    in_a_case = { steps: [ { id: "s1", type: "route", cases: [ { id: "c12", steps: [ message.("s4") ] } ], otherwise: [] } ] }
    in_everything_else = { steps: [ { id: "s1", type: "route", cases: [ { id: "c2", steps: [] } ], otherwise: [ message.("s20") ] } ] }

    assert_equal %w[ s2 c13 s21 ], [ js("nextId(#{sending.to_json}, 's')"), js("nextId(#{in_a_case.to_json}, 'c')"), js("nextId(#{in_everything_else.to_json}, 's')") ]
  end

  private
    def js(code) = JSON.parse(@vm.eval_code("JSON.stringify(#{code} ?? null)"))

    def moved(flow, from, to)
      js(<<~JS).symbolize_keys
        (() => {
          const { flow, lost } = convert(#{flow.to_json}, destinations.#{from}, destinations.#{to})
          return { flow: compact(flow), lost }
        })()
      JS
    end

    # A text up to the caret, as a person typed it in the editor for Slack.
    def typed(text, nth: 0) = { t: "text", text:, typed: { token: "here", label: "@here", nth: } }

    def calls_in(text, *before)
      js("called(#{[ *before, typed(text) ].to_json}).filter(({ t }) => t === 'token')").map { "@#{it["token"]}" }
    end

    def fields_of(result) = result[:flow]["steps"].sole["fields"]
end
