require "test_helper"

# The flow as the editor holds it, in app/javascript/editor/model.js.
class Transform::ModelTest < ActiveSupport::TestCase
  EVENTS = JSON.parse(Rails.root.join("test/fixtures/files/github_events.json").read)
  KINDS = Destination.kinds.map(&:kind)

  setup do
    @vm = Quickjs::VM.new(features: [ Quickjs::POLYFILL_CRYPTO ], timeout_msec: 10_000)
    @vm.eval_code(Transform::SOURCE)
    @vm.import(%w[ NONCE normalize compact convert nextId startsWord typedCalls listed valuesIn fieldsOf ], from: Rails.root.join("app/javascript/editor/model.js").read)
    @vm.eval_code("const { destinations, deliver } = PostieEdges")
  end

  test "a flow says the same in the editor, which has a text around each field, as when postie sends it" do
    %w[ t2 t3 t4 t5 ].each do |name|
      flow = JSON.parse(file_fixture("flows/#{name}.json").read)
      sent = EVENTS.map { Transform.run(flow, it, "slack") }.map { |outcome| outcome.is_a?(Transform::Skipped) ? [ "skip", nil ] : [ "send", outcome.payload ] }

      assert_equal flow, js("compact(normalize(#{flow.to_json}, destinations.slack))"), name
      assert_equal sent, js(<<~JS), name
        (() => {
          const flow = normalize(#{flow.to_json}, destinations.slack)
          return #{EVENTS.to_json}.map((event) => deliver("slack", flow, event, NONCE, { preview: true })).map(({ status, payload }) => [ status, payload ?? null ])
        })()
      JS
    end
  end

  test "a flow for any kind of destination becomes one that any other kind takes" do
    formats = [ { fn: "localTime" }, { fn: "link", url: { path: "event.url", fns: [] } } ]
    KINDS.each do |from|
      # Each field has whatever formats and mentions the kind has, and so has a rule.
      flow = js(<<~JS)
        (() => {
          const { fns, tokens, ids, fields } = destinations.#{from}, formats = #{formats.to_json}.filter(({ fn }) => fns[fn])
          const values = [ [], ...formats.map((format) => [ format ]) ].map((more) => ({ t: "value", value: { path: "body.title", fns: [ { fn: "first", n: 7 }, ...more ] } }))
          const list = { t: "each", list: { path: "body.commits", fns: [] }, sep: ", ", parts: values }
          const text = [ ...values, ...[ ...Object.keys(tokens), ...(ids ? [ ids.like ] : []) ].map((token) => ({ t: "token", token })), list ]
          const filter = { id: "f1", type: "filter", match: "all", rules: values.map(({ value }) => ({ value, op: "is not empty" })) }
          return { steps: [ filter, { id: "s1", type: "send", fields: Object.fromEntries(fields.map(({ name }) => [ name, text ])) } ] }
        })()
      JS
      assert_nil Transform.validate(flow, from), from

      KINDS.each { |to| assert_nil Transform.validate(moved(flow, from, to)[:flow], to), "#{from} to #{to}" }
    end
  end

  test "a limit on a list goes along to another message, and not to an endpoint, where a program reads every item" do
    flow = { steps: [ { id: "s1", type: "send", fields: { text: [ { t: "each", list: { path: "body.commits", fns: [] }, sep: ", ", most: 5, parts: [] } ] } } ] }
    most = ->(to, field) { moved(flow, "slack", to)[:flow]["steps"].sole["fields"][field].find { it["t"] == "each" }["most"] }

    assert_equal [ 5, nil ], [ most.("mail", "text"), most.("http", "body") ]
  end

  test "a flow that moves takes along the subject of a mail in its text, and leaves away what the new kind does not have" do
    title, text = [ { "t" => "value", "value" => { "path" => "body.title", "fns" => [] } } ], [ { "t" => "text", "text" => "Merged" } ]
    mail = sending.tap { it["steps"][0]["fields"] = { "subject" => title, "text" => text } }
    assert_equal({ "text" => [ *title, { "t" => "text", "text" => "\nMerged" } ] }, fields_of(moved(mail, "mail", "discord")))

    # In the editor, a text starts and ends with words, which can be none.
    { [ "Pushed ", " by someone" ] => "Pushed by someone", [ "", " Pushed" ] => "Pushed", [ "Pushed ", ", at last" ] => "Pushed, at last", [ "Pushed ", "" ] => "Pushed" }.each do |(before, after), left|
      { "here" => %w[ slack discord ], "U04MINAPRK" => %w[ slack discord ], "80351110224678912" => %w[ discord slack ] }.each do |token, (from, to)|
        flow = sending.tap { it["steps"][0]["fields"]["text"] = [ { "t" => "text", "text" => before }, { "t" => "token", "token" => token }, { "t" => "text", "text" => after } ] }
        result = moved(flow, from, to)

        assert_equal [ { "text" => [ { "t" => "text", "text" => left } ] }, [ "@#{token}" ] ], [ fields_of(result), result[:lost] ]
      end
    end
  end

  test "each field of a kind has a place to type in the editor, also one that the flow leaves out" do
    { "normalize(#{sending({ path: "body.title" }).to_json}, destinations.mail)" => %w[ text subject ], "convert(#{sending("Hi").to_json}, destinations.slack, destinations.mail).flow" => %w[ subject text ] }.each do |flow, names|
      fields = js("#{flow}.steps[0].fields")

      assert_equal names, fields.keys
      fields.each_value { |parts| assert_equal %w[ text text ], parts.values_at(0, -1).pluck("t") }
    end
  end

  test "the value that a rule had before its check took none goes with the draft, and is not saved" do
    flow = { steps: [ { id: "s1", type: "route", cases: [ { id: "c1", match: "all", rules: [ { value: { path: "body.ref", fns: [] }, op: "is empty", was: "main" } ], steps: [] } ], otherwise: [] } ] }
    kept = ->(expression) { js("(#{expression}).steps[0].cases[0].rules[0].was ?? null") }

    assert_equal "main", kept.call("convert(#{flow.to_json}, destinations.slack, destinations.http).flow")
    assert_nil kept.call("compact(#{flow.to_json})")
  end

  # What a value says is not in here, since the editor has only its path.
  test "a call that a person types is only text where it is a word of the message, and not in code or in an address" do
    calls = ->(*parts, kind: "slack") { js("typedCalls(#{parts.map { it.is_a?(String) ? { t: "text", text: it } : it }.to_json}, destinations.#{kind}.tokens)") }
    field, here = { t: "value", value: { path: "body.user", fns: [] } }, { t: "token", token: "here" }

    [ "@here", "Done @here", "Done\n@here!", "(@here)", "*@here*", "_@here_", "@hereя", "It`s @here", "`a` @here" ].each { |text| assert_equal [ "@here" ], calls.(text), text }
    [ "mina@here.example.com", "@here.example.com", "@hereby", "@here-1", "@here_team", "`@here`", "`say @here`", "```\n@here\n```", "<https://example.com|@here>" ].each { |text| assert_empty calls.(text), text }
    assert_equal %w[ @here @channel ], calls.("@channel and ", field, " @here and @here")
    assert_equal [ "@here" ], calls.({ t: "each", list: { path: "body.items", fns: [] }, sep: "\n", parts: [ { t: "text", text: "@here" } ] })
    assert_empty calls.(field, "@here"), "right behind a field, it can be an address"
    assert_empty calls.("Look ", here, " now")
    assert_empty calls.("@here", kind: "discord")
  end

  test "the values of a rule read back as they are, whatever is in them" do
    { %w[ a b ] => "a\nb", [ "Doe, Jane", "Smith" ] => %("Doe, Jane"\nSmith), [ '5" pipe', '"a, b" or c' ] => %(5" pipe\n"""a, b"" or c"), [ "", " a", "b\nc" ] => %(""\n" a"\n"b\nc") }.each do |values, text|
      assert_equal [ text, values ], [ js("listed(#{values.to_json})"), js("valuesIn(#{text.to_json})") ]
    end
    assert_equal %w[ a b c "d ], js("valuesIn(#{"a,\n b\n\nc , , \"d,".to_json})"), "a person can write commas, and stop in the middle"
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

    def fields_of(result) = result[:flow]["steps"].sole["fields"]
end
