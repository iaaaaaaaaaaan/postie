require "test_helper"

class TransformTest < ActiveSupport::TestCase
  EVENTS = JSON.parse(Rails.root.join("test/fixtures/files/github_events.json").read)

  module Build
    extend self

    def text(text) = { t: "text", text: }
    def value(path, *fns) = { t: "value", value: { path:, fns: } }
    def each(path, *parts) = { t: "each", list: { path:, fns: [] }, sep: "\n", parts: }
    def link(path, url) = value(path, { fn: "link", url: { path: url, fns: [] } })
    def send_flow(*parts) = { steps: [ { id: "s1", type: "send", fields: { text: parts } } ] }
    def filter_flow(op:, right: "a") = { steps: [ { id: "s1", type: "filter", match: "all", rules: [ { value: { path: "body.text", fns: [] }, op:, right: }.compact ] } ] }

    # A case takes every event with a text other than "a", unless its op says otherwise.
    def route_flow(*cases)
      cases = cases.each_with_index.map { |one, k| { id: "c#{k}", steps: [], **filter_flow(op: "is not", **one.slice(:op))[:steps].sole.slice(:match, :rules), **one.except(:op) } }

      { steps: [ { id: "r1", type: "route", cases:, otherwise: [] } ] }
    end
  end
  include Build

  test "a bundle lists the first line of 10 messages, and counts the rest" do
    parts = [ text("\n  Push *"), value("body.n"), text("* to "), link("body.way", "body.url"), text("  \nby octocat") ]
    messages = (1..12).map { [ { n: it, way: "the long\nway", url: "https://example.com/#{it}" }, *parts ] }

    assert_equal <<~TEXT.chomp, bundle_of(*messages, seconds: 65)
      12 events from git&lt;!here&gt;hub in 1 min:
      #{(1..10).map { "• Push *#{it}* to <https://example.com/#{it}|the long way>" }.join("\n")}
      …and 2 more
    TEXT
  end

  test "a bundle for Slack stays one message, with no line or link cut in half" do
    long_url = [ { title: "View & merge", url: "https://example.com/#{"a" * 280}" }, link("body.title", "body.url"), text(" now") ]
    long_title = [ { title: "of #{"a < b " * 60}", url: "https://example.com/1" }, text("*Build* "), link("body.title", "body.url") ]
    emoji, escaped = [ "🎉" * 5_000, "<" * 1_000 ].map { [ {}, text(it) ] }

    message = bundle_of(long_url, long_url, emoji, long_title, *[ escaped ] * 8)

    assert_operator message.size, :<=, 4_000
    lines = message.lines(chomp: true)
    assert_equal [ "• View &amp; merge now" ] * 2, lines[1..2]
    assert_equal "• #{"🎉" * 149}…", lines[3]
    assert_match(/\A• \*Build\* of (a &lt; b )+.*…\z/, lines[4])
    assert_match(/\A…and [4-8] more\z/, lines.last)
    assert_empty message.scan(/<[^<>]*$/)
  end

  { 10 => "1 min", 840 => "14 min", 10_800 => "3 h", 260_000 => "3 d" }.each do |seconds, words|
    test "a bundle of #{seconds} seconds says #{words}" do
      assert_match(/\A2 events from git&lt;!here&gt;hub in #{words}:$/, bundle_of([ {}, text("a") ], [ {}, text("b") ], seconds:))
    end
  end

  test "a chat and a mailbox take a burst as one message, and an endpoint gets each event by itself" do
    assert_equal %w[ slack discord mail ], Destination.kinds.map(&:kind).select { Transform.bundles?(it) }
  end

  test "the first message says what happened, with a link to its page, and where, for the kinds that people read" do
    first = ->(name, body, **event) { run_flow(Transform.starter("slack", name), { body:, headers: {}, event: { url: "https://postie.example.com/events/1", **event }, source: { name: "Ops <b>" } }) }
    merged = { kind: "pull_request · merged", what: "mina merged pull request #418: <!channel> Charge > twice", link: "https://github.com/acme/shop/pull/418" }
    ping = { kind: "ping", what: "mina connected GitHub", link: "https://postie.example.com/events/1" }

    assert_equal sent("<#{merged[:link]}|mina merged pull request #418: &lt;!channel&gt; Charge &gt; twice> · acme/shop"), first.("github", { repository: { full_name: "acme/shop" } }, **merged)
    assert_equal sent("<#{ping[:link]}|mina connected GitHub> · the whole organization"), first.("github", { organization: {} }, **ping)
    assert_instance_of Transform::Skipped, first.("github", {}, **merged, kind: "pull_request · labeled")
    %w[ sns generic ].each { assert_equal sent("<#{ping[:link]}|Backup finished> · Ops &lt;b&gt;"), first.(it, {}, kind: nil, what: "Backup finished", link: ping[:link]) }
  end

  # Four flows built in the editor, run on 22 GitHub events, with the text each event should give.
  {
    "t2" => [ 11, ->(e) {
      b = e["body"]
      case [ kind(e), b["action"] ]
      in [ "push", _ ] then push_header(b)
      in [ "issues", "opened" ] then "New issue ##{b["issue"]["number"]} <#{b["issue"]["html_url"]}|#{escape(b["issue"]["title"])}> by #{escape(b["sender"]["login"])}"
      in [ "pull_request", _ ] if b["pull_request"]["merged"] then "PR ##{b["number"]} merged"
      else nil
      end
    } ],
    "t3" => [ 4, ->(e) { starter_text(e) if e["body"]["ref"] == "refs/heads/main" } ],
    "t4" => [ 7, ->(e) { "#{push_header(e["body"])}\n#{commit_lines(e["body"])}" if kind(e) == "push" } ],
    "t5" => [ 1, ->(e) {
      b = e["body"]
      "<!here> Issue ##{b["issue"]["number"]} <#{b["issue"]["html_url"]}|#{escape(b["issue"]["title"])}> is labeled urgent" if kind(e) == "issues" && b.dig("label", "name") == "urgent"
    } ]
  }.each do |name, (sends, text)|
    test "flow #{name} sends #{sends} of #{EVENTS.size} events with the expected text" do
      flow = JSON.parse(file_fixture("flows/#{name}.json").read)
      results = EVENTS.map { run_flow(flow, it) }

      assert_equal [ sends, EVENTS.size - sends ], [ results.count { it.is_a?(Transform::Sent) }, results.count { it.is_a?(Transform::Skipped) } ]
      EVENTS.zip(results).each do |event, result|
        expected = instance_exec(event, &text)
        expected ? assert_equal(sent(expected), result, "event #{event["event"]["id"]}") : assert_instance_of(Transform::Skipped, result, "event #{event["event"]["id"]}")
      end
    end
  end

  test "Slack markup in a webhook stays text" do
    event = push_event(message: "<!here> & <!channel> <https://example.com|click>")

    text = run_flow(flow("t4"), event).payload["text"]

    assert_includes text, "&lt;!here&gt; &amp; &lt;!channel&gt; &lt;https://example.com|click&gt;"
    assert_no_match(/<!/, text)
  end

  test "a key, a header and the name of a source stay text" do
    event = envelope("<!channel>" => [ "<!here>" ]).merge(headers: { "x-a" => "<!channel>" }, source: { name: "<!here>" })

    assert_equal sent('{"&lt;!channel&gt;":["&lt;!here&gt;"]} &lt;!channel&gt; &lt;!here&gt;'), run_flow(send_flow(value("body"), text(" "), value("headers.x-a"), text(" "), value("source.name")), event)
  end

  test "text typed in a Send is escaped too, and @here comes from its token" do
    flow = send_flow({ t: "token", token: "here" }, text(" <!channel> & <https://example.com|View> *bold*"))

    assert_equal sent("<!here> &lt;!channel&gt; &amp; &lt;https://example.com|View&gt; *bold*"), run_flow(flow, envelope)
  end

  test "a body that is not an object, and a value that is missing or empty" do
    assert_equal sent("[1,2]"), run_flow(send_flow(value("body")), envelope.merge(body: [ 1, 2 ]))
    assert_equal sent("a"), run_flow(send_flow(value("body")), envelope.merge(body: "a"))
    assert_equal sent("ab"), run_flow(send_flow(text("a"), value("body.missing.value"), text("b")), envelope)
    assert_equal sent("a-b"), run_flow(send_flow(text("a"), value("body.text", { fn: "fallback", value: "-" }), text("b")), envelope(text: ""))
  end

  test "a marker made by a webhook stays text, even with the nonce of an earlier run" do
    peek = "#{Transform::SOURCE};\nfunction postieRun(kind, flow, input, nonce) { return JSON.stringify({ status: \"send\", payload: { text: nonce } }) }"
    nonce = stub_const(Transform, :SOURCE, peek) { run_flow(Transform.starter("slack"), envelope).payload["text"] }
    marker = "\u0001#{nonce}:<!channel>\u0002"

    assert_operator nonce.size, :>=, 16
    assert_equal sent("#{nonce}:&lt;!channel&gt;"), run_flow(send_flow(value("body.text")), envelope(text: marker))
  end

  test "First characters counts characters, so it never cuts an emoji in half" do
    assert_equal sent("Ship 🎉"), run_flow(send_flow(value("body.text", { fn: "first", n: 6 })), envelope(text: "Ship 🎉 release"))
  end

  test "Slack shows a time in the zone of each reader" do
    flow = send_flow(value("body.at", { fn: "localTime" }))

    assert_equal sent("<!date^1796981400^{date_short_pretty} at {time}|2026-12-11 09:30 UTC>"), run_flow(flow, envelope(at: "2026-12-11T09:30:00Z"))
  end

  # Each check of a rule, with values that pass it and values that do not.
  {
    [ "is", "7" ] => [ [ 7, "7" ], [ 70, nil ] ],
    [ "is not", "7" ] => [ [ 70, nil, :missing ], [ 7, "7" ] ],
    [ "is one of", [ "ada", "a, b" ] ] => [ [ "ada", "a, b" ], [ "a", nil ] ],
    [ "is one of", "ada, 7" ] => [ [ "ada", 7 ], [ "ada, 7", nil ] ],
    [ "contains", "da" ] => [ [ "Idaho", [ "ada", "da" ] ], [ "IDA", [ "ada" ], nil ] ],
    [ "starts with", "ad" ] => [ [ "ada" ], [ "mad", nil ] ],
    [ "ends with", "da" ] => [ [ "ada" ], [ "dad", nil ] ],
    [ "greater than", "6" ] => [ [ 7, "10" ], [ 6, "ada", :missing ] ],
    [ "less than", "7" ] => [ [ 6, "-10" ], [ 7, "ada", :missing ] ],
    "is empty" => [ [ nil, :missing, "", [], {} ], [ 0, false, "ada", [ nil ], { id: nil } ] ],
    "is not empty" => [ [ 0, false, "ada", [ nil ], { id: nil } ], [ nil, :missing, "", [], {} ] ],
    "is true" => [ [ true ], [ false, "true", 1, :missing ] ],
    "is false" => [ [ false ], [ true, 0, "", :missing ] ]
  }.each do |(op, right), (passing, stopped)|
    test "a rule that a value #{[ op, right&.inspect ].compact.join(" ")}" do
      flow = { steps: [ *filter_flow(op:, right:)[:steps], { id: "s2", type: "send", fields: { text: [ text("Hi") ] } } ] }

      assert_equal passing, (passing + stopped).select { |value| run_flow(flow, envelope(value == :missing ? {} : { text: value })) == sent("Hi") }
    end
  end

  test "a date without a time is the start of that day" do
    assert_equal [ "2026-12-01 00:00 UTC", "2026-12-01", "10 days ago" ],
      %w[ datetime date relative ].map { |style| run_flow(send_flow(value("body.due", { fn: "date", style: })), envelope(due: "2026-12-01")).payload["text"] }
  end

  test "only http and https values become links" do
    flow = send_flow(value("body.title", { fn: "link", url: { path: "body.url", fns: [] } }))

    { "https://example.com/a" => "<https://example.com/a|Hi>", "http://example.com/a" => "<http://example.com/a|Hi>",
      "javascript:alert(1)" => "Hi", "mailto:a@example.com" => "Hi", "example.com" => "Hi", nil => "Hi" }.each do |url, text|
      assert_equal sent(text), run_flow(flow, envelope(title: "Hi", url:)), url.inspect
    end
  end

  test "a message must have text" do
    assert_equal Transform::Failed.new("Slack needs text, and the text is empty."), run_flow(send_flow(value("body.missing")), envelope)
    assert_equal Transform::Failed.new("Slack needs text, and the text is empty."), run_flow(send_flow, envelope)
  end

  {
    "a filter whose rules do not match" => [ Build.filter_flow(op: "is"), "Skipped at Only continue if: the event did not match its rules, so postie sent nothing." ],
    "a filter in a case" => [ Build.route_flow({ steps: Build.filter_flow(op: "is")[:steps] }), "Skipped at Only continue if: the event did not match its rules, so postie sent nothing." ],
    "a case without a Send" => [ Build.route_flow({ label: "Closed" }), "The Closed case took this event and had no Send, so postie sent nothing." ],
    "a case without a Send and without a name" => [ Build.route_flow({ op: "is" }, {}), "The Case 2 case took this event and had no Send, so postie sent nothing." ],
    "a route whose cases do not match" => [ Build.route_flow({ op: "is" }), "No case matched, and Everything else had no Send, so postie sent nothing." ],
    "a filter that lets the event through to no Send" => [ Build.filter_flow(op: "is not"), "The steps ended without a Send, so postie sent nothing." ],
    "no step at all" => [ { steps: [] }, "The steps ended without a Send, so postie sent nothing." ]
  }.each do |stop, (flow, reason)|
    test "a flow that comes to #{stop} skips the event, and says so, also of a large one" do
      [ false, true ].each { |large| assert_equal Transform::Skipped.new(reason:), run_flow(flow, envelope(text: "b"), large:) }
    end

    test "the editor says of #{stop} the same as the page of an event, for the flow as it is" do
      editor = "#{Transform::SOURCE};\nfunction postieRun(kind, transform, input, nonce) { const flow = JSON.parse(transform), result = PostieEdges.deliver(kind, flow, JSON.parse(input), nonce, { preview: true }); return JSON.stringify({ status: result.status, reason: PostieCore.whyNothing(flow, result) }) }"

      stub_const(Transform, :SOURCE, editor) do
        assert_equal reason.sub("did not", "does not").sub("had no", "has no").sub("sent nothing", "sends nothing"), run_flow(flow, envelope(text: "b")).reason
      end
    end
  end

  test "a valid flow has no error" do
    [ Transform.starter("slack"), *%w[ t2 t3 t4 t5 ].map { flow(it) } ].each { assert_nil validate_flow(it) }
  end

  {
    "not a flow" => [ "nope", 'A transform is { "steps": [...] }.' ],
    "an object without steps" => [ {}, "The steps are not a list." ],
    "a step postie does not know" => [ { steps: [ { id: "s1", type: "code" } ] }, '"code" is not a step. A step is filter, route or send.' ],
    "an id that every object has" => [ { steps: [ { id: "__proto__", type: "send", fields: {} } ] }, "A step has a wrong id." ],
    "a step after Send" => [ { steps: [ { id: "s1", type: "send", fields: {} }, { id: "s2", type: "send", fields: {} } ] }, "A Send ends the run, so no step can follow it." ],
    "a field Slack does not have" => [ { steps: [ { id: "s1", type: "send", fields: { blocks: [] } } ] }, "Slack has no field blocks." ],
    "a rule postie does not know" => [ Build.filter_flow(op: "runs"), '"runs" is not a rule.' ],
    "a format postie does not know" => [ Build.send_flow(Build.value("body.text", { fn: "eval" })), '"eval" is not a format for Slack.' ],
    "a format after a Slack format" => [ Build.send_flow(Build.value("body.url", { fn: "link", url: { path: "body.url", fns: [] } }, { fn: "upper" })), "Slack formats come last: UPPER CASE cannot follow one." ],
    "For each three deep" => [ Build.send_flow(Build.each("body.items", Build.each("items", Build.each("items", Build.value("id"))))), '"For each" goes 2 levels deep at most.' ],
    "For each of at most no item" => [ Build.send_flow({ **Build.each("body.items", Build.value("")), most: 0 }), '"at most" has to be a whole number, 1 or more. Leave it empty for all items.' ],
    "a Slack format on the list of For each" => [
      Build.send_flow({ t: "each", list: { path: "body.url", fns: [ { fn: "link", url: { path: "body.url", fns: [] } } ] }, sep: "", parts: [ Build.value("", { fn: "replace", find: "https://example.com", with: "!channel" }) ] }),
      "Link cannot format the list of a For each."
    ],
    "a flow larger than 64 KB" => [ Build.send_flow({ t: "text", text: "x" * 64.kilobytes }), "The transform is larger than 64 KB." ],
    "a null character, which the database refuses" => [ Build.send_flow(Build.text("a\0")), "The transform has a null character, which postie cannot store." ]
  }.each do |name, (flow, message)|
    test "#{name} is refused" do
      assert_equal message, validate_flow(flow)
      assert_equal Transform::Failed.new(message), run_flow(flow, envelope)
    end
  end

  test "the size of a flow counts each character as the editor does, and a person can type what JSON has for a null character" do
    assert_nil validate_flow(send_flow(text("<" * 60.kilobytes)))
    assert_equal sent("\\u0000"), run_flow(send_flow(text("\\u0000")), envelope)
  end

  test "an endpoint gets no empty body" do
    [ [], [ text(" \n") ], [ value("body.missing") ] ].each do |parts|
      assert_equal Transform::Failed.new("The body is empty."), run_flow({ steps: [ { id: "s1", type: "send", fields: { body: parts } } ] }, envelope, "http")
    end
  end

  # Bodies for an endpoint, with ‹fields› of this event.
  JSON_EVENT = {
    title: %(Fix "it"\nC:\\new), number: 7, zero: 0, open: true, none: nil, empty: "", labels: [ "a", %(b "c") ], user: { login: "mina" }, digits: "2026", object: %({"$ne":null}),
    items: [ { n: 1, say: %("hi") }, { n: 2, say: "a\tb" }, { n: 3, say: "é" } ]
  }

  {
    "a text in quotes" => [ %({"text":"‹title›"}), { "text" => JSON_EVENT[:title] } ],
    "two fields in the same quotes" => [ %({"text":"#‹number›: ‹title›"}), { "text" => "#7: #{JSON_EVENT[:title]}" } ],
    "values without quotes" => [ "[‹number›,‹zero›,‹open›,‹labels›,‹user›]", [ 7, 0, true, [ "a", %(b "c") ], { "login" => "mina" } ] ],
    "a text without quotes, which stays a text whatever is in it" => [ "[‹title›,‹digits›,‹object›]", [ JSON_EVENT[:title], "2026", %({"$ne":null}) ] ],
    "values that are empty or not there" => [ %({"a":‹none›,"b":‹missing.value›,"c":‹empty›,"d":"‹missing›"}), { "a" => nil, "b" => nil, "c" => "", "d" => "" } ],
    "an object and a list in quotes" => [ %({"user":"‹user›","labels":"‹labels›"}), { "user" => %({"login":"mina"}), "labels" => [ "a", %(b "c") ].to_json } ],
    "a field in a key" => [ %({"‹title›":1}), { JSON_EVENT[:title] => 1 } ],
    "line breaks that a person typed, also in quotes" => [ %({\n  "text": "a\n\tb \\" ‹number›"\n}), { "text" => %(a\n\tb " 7) } ]
  }.each do |what, (typed, read)|
    test "a body of JSON around #{what} is JSON, also of a large event" do
      [ false, true ].each { |large| assert_equal read, JSON.parse(body_of(typing(typed), JSON_EVENT, large:)) }
    end
  end

  {
    "a form" => [ "text=‹title›&n=‹number›", "text=#{JSON_EVENT[:title]}&n=7" ],
    "a text that starts like a list" => [ "[‹user.login›] ‹title›", "[mina] #{JSON_EVENT[:title]}" ],
    "a field by itself" => [ "‹title›", JSON_EVENT[:title] ],
    "a field in quotes by itself" => [ %("‹title›"), %("#{JSON_EVENT[:title]}") ],
    "JSON that lacks its end" => [ %({"text":"‹title›"), %({"text":"#{JSON_EVENT[:title]}") ],
    "a key without quotes" => [ "{‹user.login›: 1}", "{mina: 1}" ],
    "a field against a number" => [ %({"n":1‹title›}), %({"n":1#{JSON_EVENT[:title]}}) ],
    "a field inside of an escape" => [ %({"n":"\\‹title›n"}), %({"n":"\\#{JSON_EVENT[:title]}n"}) ],
    "JSON on each of two lines" => [ %({"n":‹number›}\n{"t":"‹title›"}), %({"n":7}\n{"t":"#{JSON_EVENT[:title]}"}) ],
    "JSON without a field" => [ %({ "a": 1.0,\n"b": [ ] }), %({ "a": 1.0,\n"b": [ ] }) ]
  }.each do |what, (typed, body)|
    test "a body of #{what} goes out as it is, byte for byte, also of a large event" do
      [ false, true ].each { |large| assert_equal body, body_of(typing(typed), JSON_EVENT, large:) }
    end
  end

  test "a value with a format is what the format makes of it, and what a person typed for an empty one goes as they typed it" do
    formats = { "labels" => { fn: "count" }, "digits" => { fn: "first", n: 2 }, "missing" => { fn: "fallback", value: "0" }, "none" => { fn: "fallback", value: "say \"none\"" }, "object" => { fn: "fallback", value: "0" } }
    parts = formats.flat_map { |path, format| [ text(","), value("body.#{path}", format) ] }.drop(1)

    assert_equal '[2,"20",0,"say \"none\"","{\"$ne\":null}"]', body_of([ text("["), *parts, text("]") ], JSON_EVENT)
  end

  test "For each stays JSON in a list and in quotes, and counts the rest only where a text can say it" do
    say = [ text('{"n":'), value("n"), text(',"say":"'), value("say"), text('"}') ]
    rows = { t: "each", list: { path: "body.items", fns: [] }, sep: ", ", most: 2, parts: say }
    lines = { t: "each", list: { path: "body.items", fns: [] }, sep: "\n", most: 2, parts: [ text("• "), value("say") ] }

    [ false, true ].each do |large|
      assert_equal '{"rows":[{"n":1,"say":"\"hi\""}, {"n":2,"say":"a\tb"}],"text":"• \"hi\"\n• a\tb\n…and 1 more"}', body_of([ text('{"rows":['), rows, text('],"text":"'), lines, text('"}') ], JSON_EVENT, large:)
    end
  end

  test "For each writes a comma between the items of a JSON list where only white space stands, and nowhere else" do
    each = ->(sep, *parts) { { t: "each", list: { path: "body.items", fns: [] }, sep:, parts: } }
    n, say = value("n"), [ text('{"say":"'), value("say"), text('"}') ]

    {
      "a line break" => [ [ text("["), each.("\n", *say), text("]") ], %([{"say":"\\"hi\\""},\n{"say":"a\\tb"},\n{"say":"é"}]) ],
      "nothing" => [ [ text("["), each.("", n), text("]") ], "[1,2,3]" ],
      "members of an object" => [ [ text("{"), each.("\n", text('"'), n, text('":'), value("say")), text("}") ], %({"1":"\\"hi\\"",\n"2":"a\\tb",\n"3":"é"}) ],
      "a comma before each item" => [ [ text("[0"), each.("\n", text(","), value("say")), text("]") ], %([0,"\\"hi\\""\n,"a\\tb"\n,"é"]) ],
      "a comma after each item" => [ [ text("["), each.("\n", value("say"), text(", ")), text("0]") ], %(["\\"hi\\"", \n"a\\tb", \n"é", 0]) ],
      "items that are still empty" => [ [ text("["), value("body.title"), text(",["), each.("\n", text("")), text("]]") ], %([#{JSON_EVENT[:title].to_json},[\n\n]]) ],
      "a list in quotes" => [ [ text('["'), each.("\n", n), text('"]') ], '["1\n2\n3"]' ],
      "JSON on each line" => [ [ each.("\n", *say) ], %({"say":""hi""}\n{"say":"a\tb"}\n{"say":"é"}) ],
      "a list that is no JSON" => [ [ text("[mina] "), each.("\n", n) ], "[mina] 1\n2\n3" ]
    }.each do |what, (parts, body)|
      [ false, true ].each { |large| assert_equal body, body_of(parts, JSON_EVENT, large:), what }
    end
  end

  test "a list without items leaves no comma behind in a body of JSON" do
    items = { t: "each", list: { path: "body.items", fns: [] }, sep: ",", parts: [ value("") ] }

    { "[#]" => "[]", "[1, #]" => "[1]", "[#, 2]" => "[ 2]", "[1, #, 2]" => "[1, 2]", "[#, #]" => "[ ]", "[1,#,#,2]" => "[1,2]", '{"a":[#],"b":"#"}' => '{"a":[],"b":""}', '{"a":[#],"b":"a, #"}' => '{"a":[],"b":"a, "}' }.each do |typed, body|
      assert_equal body, body_of(typed.split(/(#)/).map { it == "#" ? items : text(it) }, { items: [] }), typed
    end
    assert_equal "a, , b", body_of([ text("a, "), items, text(", b") ], { items: [] }), "no JSON"
  end

  test "a list without items leaves the comma that is not its own, where its items bring theirs or are still empty" do
    list = ->(*parts) { { t: "each", list: { path: "body.items", fns: [] }, sep: "\n", parts: } }

    {
      "[1,2]" => [ [ text("[1,"), list.(value(""), text(",")), text("2]") ], [ text("[1"), list.(text(","), value("")), text(",2]") ], [ text("[1,"), list.(text(" ")), text("2]") ] ],
      '{"a":1,"b":2}' => [ [ text('{"a":1,'), list.(text('"k":true,')), text('"b":2}') ] ]
    }.each { |body, typed| typed.each { |parts| assert_equal body, body_of(parts, { items: [] }), parts.to_s } }
  end

  test "a large text and a large list stay JSON in a body of JSON, without all of the memory that they need" do
    event = { log: "say \"no\"\t\\ é\n" * 100_000, items: Array.new(20_000) { { "sku" => "SKU-\"#{it}\"", "price" => 1.0 } } }
    typed = [ text('{"log":"'), value("body.log"), text('","bare":'), value("body.log"), text(',"items":'), value("body.items"), text(',"as text":"'), value("body.items"), text('"}') ]
    items = event[:items].map { it.merge("price" => 1) }

    body = stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) { body_of(typed, event, large: true) }
    assert JSON.parse(body) == { "log" => event[:log], "bare" => event[:log], "items" => items, "as text" => items.to_json }, "the endpoint reads something else"
  end

  test "a run that takes too long stops" do
    items = Array.new(100_000) { { id: it } }

    stub_const(Transform, :TIME_LIMIT, 10) do
      assert_equal Transform::Failed.new("The transform took longer than 10 ms."), run_flow(send_flow(*Array.new(6) { value("body") }), envelope(items:))
    end
  end

  test "a run that needs too much memory stops" do
    stub_const(Transform, :MEMORY_LIMIT, 4.megabytes) do
      assert_equal Transform::Failed.new("The transform needed more than 4 MB."), run_flow(Transform.starter("slack"), envelope(text: "x" * 8.megabytes))
    end
  end

  test "a large event takes the memory of what the flow reads of it, and one that it reads more of than that is too large to transform" do
    event = envelope(title: "Nightly", note: "x" * 8.megabytes)

    stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
      assert_equal sent("Nightly: xxx"), run_flow(send_flow(value("body.title"), text(": "), value("body.note", { fn: "first", n: 3 })), event, large: true)
      assert_match(/\AThe event is too large to transform. The transform (needed more than 4 MB.|ended without a result. It may need more than 4 MB.)\z/,
        run_flow(send_flow(value("body.note")), event, large: true).message)
    end
  end

  test "a flow that reads keys of a large text gets no text" do
    flow, event = send_flow(text("Lines: "), each("body", text("["), value("id"), text("]")), value("body.id")), envelope("#{"step passed\n" * 250_000}✓")

    stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
      assert_equal run_flow(flow, event), run_flow(flow, event, large: true)
    end
    assert_equal sent("Lines: []"), run_flow(flow, event)
  end

  test "a flow that writes a large value out whole, to a kind that sends it uncut, sends what it would send with the whole event" do
    items = Array.new(20_000) { { "sku" => "SKU-#{it}", "price" => 1.0, "note" => "“#{it}”" } }
    flow = { steps: [ { id: "s1", type: "send", fields: { body: [ text("{\"order\":"), value("body.order"), text(",\"items\":"), value("body.items"), text("}") ] } } ] }
    event = envelope(order: 42, items:)

    stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
      assert_equal run_flow(flow, event, "http"), run_flow(flow, event, "http", large: true)
    end
    assert_equal({ "order" => 42, "items" => items.map { it.merge("price" => 1) } }, JSON.parse(run_flow(flow, event, "http").payload["body"]))
  end

  test "an envelope can come as its JSON" do
    flow, envelope = send_flow(value("body.text")), envelope(text: "é <b>")

    assert_equal run_flow(flow, envelope), run_flow(flow, envelope.to_json)
    assert_equal sent("é &lt;b&gt;"), run_flow(flow, envelope.to_json)
  end

  test "a run that would read too much text fails before it searches" do
    flow = filter_flow(op: "contains", right: "#{"a" * 99}b")

    assert_equal read_too_much, run_flow(flow, envelope(text: "a" * 1.megabyte))
  end

  test "First line is the first line that says something" do
    { "Round prices" => "Round prices", "\r\n  Round prices \r\n\r\nThe total was a cent off.\r\n" => "Round prices", " \n" => "" }.each do |message, line|
      assert_equal sent("- #{line}"), run_flow(send_flow(text("- "), value("body.message", { fn: "line" })), envelope(message:))
    end
  end

  test "For each writes at most so many items and counts the others, however many there are" do
    lines = ->(items) { run_flow(send_flow({ **each("body.items", text("• "), value("")), most: 2 }), envelope(items:)) }

    assert_equal sent("• a\n• b\n…and 1 more"), lines.(%w[ a b c ])
    assert_equal sent("• a\n• b"), lines.(%w[ a b ])
    assert_equal sent("• a\n• b\n…and 199998 more"), lines.([ "a", "b", *Array.new(199_998) ])
  end

  test "For each counts its items, so a long list of empty items stops at the read limit" do
    flow = send_flow(text("Items:"), each("body.items", value("id"), value("name"), value("url")))

    assert_equal read_too_much, run_flow(flow, envelope(items: Array.new(200_000)))
  end

  test "For each counts the text it writes for each item, so a long text over a list stops at the read limit" do
    flow = send_flow(each("body.items", text("x" * 60_000)))

    assert_equal read_too_much, run_flow(flow, envelope(items: Array.new(1_000)))
  end

  test "For each counts the text it writes between items, so a long one over a list stops at the read limit" do
    flow = send_flow({ t: "each", list: { path: "body.items", fns: [] }, sep: "x" * 60_000, parts: [] })

    assert_equal read_too_much, run_flow(flow, envelope(items: Array.new(1_000)))
  end

  test "a rule that searches a list counts its items, so a long list stops at the read limit" do
    flow = { steps: [ { id: "f1", type: "filter", match: "any", rules: Array.new(20) { { value: { path: "body.items", fns: [] }, op: "contains", right: "x" } } } ] }

    # On a busy machine, the time limit could stop the run before it reads that much.
    stub_const(Transform, :TIME_LIMIT, 60_000) do
      assert_equal read_too_much, run_flow(flow, envelope(items: Array.new(200_000)))
    end
  end

  test "a rule that finds its text early in a long list matches, since it reads no further" do
    flow = { steps: [
      { id: "f1", type: "filter", match: "all", rules: [ { value: { path: "body.items", fns: [] }, op: "contains", right: "x" } ] },
      { id: "s1", type: "send", fields: { text: [ text("Matched") ] } }
    ] }

    assert_equal sent("Matched"), run_flow(flow, envelope(items: [ "x", *Array.new(99_999) ]))
  end

  test "the editor's preview of the steps a run did not reach stops at the read limit too" do
    editor = "#{Transform::SOURCE};\nfunction postieRun(kind, flow, input, nonce) { const r = PostieEdges.deliver(kind, JSON.parse(flow), JSON.parse(input), nonce, { preview: true }); return JSON.stringify({ status: r.status, payload: r.payload, message: r.message }) }"
    flow = { steps: [
      { id: "f1", type: "filter", match: "all", rules: [ { value: { path: "body.kind", fns: [] }, op: "is", right: "big" } ] },
      { id: "s1", type: "send", fields: { text: [ each("body.items", value("id"), value("name"), value("url")) ] } }
    ] }

    stub_const(Transform, :SOURCE, editor) do
      assert_instance_of Transform::Skipped, run_flow(flow, envelope(kind: "small", items: Array.new(200_000)))
    end
  end

  test "a result that postie cannot read fails, without the values of the event" do
    unreadable = "#{Transform::SOURCE};\nfunction postieRun(kind, flow, input) { return JSON.stringify({ status: \"send\", payload: { text: JSON.parse(input).body.text.slice(0, 8) } }) }"

    stub_const(Transform, :SOURCE, unreadable) do
      assert_equal Transform::Failed.new("The transform gave a result that postie cannot read."), run_flow(Transform.starter("slack"), envelope(text: "SECRET 🎉"))
    end
  end

  test "an error inside the run does not tell the values of the event" do
    throws = "#{Transform::SOURCE};\nfunction postieRun(kind, flow, input) { throw new Error(input) }"

    stub_const(Transform, :SOURCE, throws) do
      assert_equal Transform::Failed.new("The transform failed inside postie (RuntimeError)."), run_flow(Transform.starter("slack"), envelope(text: "SECRET"))
    end
  end

  private
    # Each message is the body of an event, and the parts that postie sends for it.
    def bundle_of(*messages, seconds: 60)
      lines = messages.map { |body, *parts| Transform.run(send_flow(*parts), envelope(body), "slack", line: true).line }

      Transform.bundle(lines, "slack", source: "git<!here>hub", seconds:)["text"]
    end

    # The parts of a text with ‹fields› of the body.
    def typing(string) = string.split(/(‹.*?›)/).map { it.start_with?("‹") ? value("body.#{it[1..-2]}") : text(it) }

    def body_of(parts, body, large: false)
      run_flow({ steps: [ { id: "s1", type: "send", fields: { body: parts } } ] }, envelope(body), "http", large:).payload["body"]
    end

    def run_flow(flow, envelope, kind = "slack", large: false) = Transform.run(flow, envelope, kind, large:)
    def validate_flow(flow, kind = "slack") = Transform.validate(flow, kind)
    def sent(text) = Transform::Sent.new({ "text" => text })
    def read_too_much = Transform::Failed.new("The transform reads more than 10 million characters. A search reads its text once for every 8 characters it looks for.")
    def flow(name) = JSON.parse(file_fixture("flows/#{name}.json").read)
    def kind(event) = event["headers"]["x-github-event"]
    def escape(text) = text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
    def starter_text(event) = escape("#{kind(event)} by #{event["body"]["sender"]["login"]} in #{event["body"]["repository"]["full_name"]}")
    def push_header(body) = escape("#{body["pusher"]["name"]} pushed #{body["commits"].size} commit(s) to #{body["ref"].delete_prefix("refs/heads/")}")
    def commit_lines(body) = body["commits"].map { "• <#{it["url"]}|#{it["id"][0, 7]}> #{escape(it["message"])}" }.join("\n")

    def envelope(body = {})
      { body:, headers: {}, event: { id: 1, url: "https://postie.example.com/events/1", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }
    end

    def push_event(message:)
      EVENTS.find { kind(it) == "push" }.deep_dup.tap { it["body"]["commits"].first["message"] = message }
    end
end
