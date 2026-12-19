require "test_helper"

# What a flow makes for an issue tracker, a queue and a bucket.
class Transform::RecordsTest < ActiveSupport::TestCase
  TRACKERS = %w[ github_issues linear ]
  J = "\u2060" # shows nothing, and keeps characters apart

  test "an issue has a title, a body, labels, a value that later events share, and a state" do
    flow = sending title: [ text("Dispute  "), value("id"), text("\n*now*") ], body: [ text("*Charge* "), value("charge") ], labels: [ text("billing, "), value("label"), text(",,") ], key: [ value("id") ], state: [ text(" Closed ") ]
    sent = send_to("github_issues", flow, "id" => "dp_1_2", "charge" => "ch_1", "label" => "needs_response")

    assert_equal({ "title" => "Dispute dp_1_2 now", "body" => "**Charge** ch\\_1", "labels" => [ "billing", "needs_response" ], "key" => "dp_1_2", "state" => "closed" }, sent.payload)
    assert_equal [ "dp_1_2", "Charge ch_1" ], [ sent.thread, sent.shown.sum("") { it["text"] } ]
  end

  test "an issue without a title has the first line of its body, and no value and no labels when the event has none" do
    TRACKERS.each do |kind|
      sent = send_to(kind, sending(body: [ value("text") ], key: [ value("none") ], state: [ value("none") ]), "text" => "#{"é" * 300}\nmore")

      assert_equal [ "#{"é" * 255}…", "open" ], sent.payload.values_at("title", "state"), kind
      assert_equal %w[ title body state ].sort, sent.payload.keys.sort
      assert_nil sent.thread
    end
  end

  test "code can give labels as a list" do
    sent = send_to("github_issues", code("return { body: 'a', labels: [ 'good first issue', 5 ], key: 7 }"), {})

    assert_equal [ [ "good first issue", "5" ], "7" ], sent.payload.values_at("labels", "key")
  end

  # A list of the event is in a text as JSON, and GitHub's own labels are objects.
  test "a list of the event gives a label for each item" do
    flow = ->(*parts) { sending(body: [ text("a") ], labels: parts) }
    event = { "labels" => [ "bug", "p1", " good  first issue", nil ], "objects" => [ { "id" => 1, "name" => "bug" }, { "id" => 2, "name" => "p1" } ], "label" => { "name" => "bug" }, "none" => [], "odd" => "[bug", "nested" => [ "bug", [ "p1", { "name" => "p2" } ] ] }

    {
      flow.(value("labels")) => [ "bug", "p1", "good first issue" ],
      flow.(text("billing, "), value("labels")) => [ "billing", "bug", "p1", "good first issue" ],
      flow.(value("objects"), text(",billing")) => [ "bug", "p1", "billing" ],
      flow.(value("label"), text(","), value("odd")) => [ "bug", "[bug" ],
      flow.(value("none")) => nil,
      flow.(value("nested")) => [ "bug", "p1", "p2" ],
      code("return { body: 'a', labels: body.labels }") => [ "bug", "p1", "good first issue" ],
      code("return { body: 'a', labels: body.objects }") => [ "bug", "p1" ],
      code("return { body: 'a', labels: body.label }") => [ "bug" ],
      code("return { body: 'a', labels: [ body.objects, 'billing' ] }") => [ "bug", "p1", "billing" ],
      code("return { body: 'a', labels: 'billing, ' + github.text(body.objects) }") => [ "billing", "bug", "p1" ]
    }.each { |transform, labels| assert_equal [ labels ], [ send_to("github_issues", transform, event).payload["labels"] ], transform }
  end

  {
    { body: [] } => "needs a body, and the body is empty.",
    { body: [ { "t" => "text", "text" => "a" } ], state: [ { "t" => "text", "text" => "done" } ] } => "The state of an issue is open or closed, and not done.",
    { body: [ { "t" => "text", "text" => "a" * 50_001 } ] } => "takes at most 50,000 characters, and First characters shortens a long value."
  }.each do |fields, error|
    test "an issue that #{error}" do
      TRACKERS.each { |kind| assert_match(/#{Regexp.escape(error)}\z/, send_to(kind, sending(**fields), {}).message) }
    end
  end

  test "Linear has no labels, and says what it takes" do
    assert_equal "Linear takes title, body, key and state. Remove labels.", send_to("linear", code("return { body: 'a', labels: 'b' }"), {}).message
  end

  # ---------- nothing that a webhook writes is markup ----------

  # As GitHub's own renderer reads them: a @ or a # after a backslash still makes a mention, and so does `\\$` a formula.
  HOSTILE = {
    "@octocat, (@github/docs) a@b.example _@c" => { "github_issues" => "@#{J}octocat, (@#{J}github/docs) a@b.example \\_@c" },
    "#1 GH-2 acme/billing#3 &#64;a" => { "github_issues" => "\\##{J}1 GH-#{J}2 acme/billing##{J}3 \\&##{J}64;a" },
    "[a](https://evil.example) <https://evil.example|b>" => TRACKERS.index_with { "\\[a\\](<https://evil.example>) \\<<https://evil.example%7Cb>\\>" },
    "[a][b]\n\n[b]: https://evil.example" => TRACKERS.index_with { "\\[a\\]\\[b\\]\n\n\\[b\\]: <https://evil.example>" },
    "<!-- postie a b --> <img src=x> &lt;" => TRACKERS.index_with { "\\<!-- postie a b --> \\<img src=x> \\&lt;" },
    "ftp://a_b.example<img src=x> FTP://a<!-- postie a b -->" => { "github_issues" => "ftp:#{J}//a\\_b.example\\<img src=x> FTP:#{J}//a\\<!-- postie a b -->" },
    "$\\href{//evil.example}{a}$" => { "github_issues" => "<span>$</span>\\\\href{//evil.example}{a}<span>$</span>" },
    "$5" => { "github_issues" => "$5" },
    "+++ a\n# b" => { "github_issues" => "\\+++ a\n\\# b", "linear" => "\\+++ a  \n\\# b" },
    "https://linear.app/acme/profiles/mina https://LINEAR.app:443/a/%70rofiles/b https://linear.app/acme/issue/ENG-1/a" => {
      "linear" => "https:#{J}//linear.#{J}app/acme/profiles/mina https:#{J}//LINEAR.#{J}app:443/a/%70rofiles/b https:#{J}//linear.#{J}app/acme/issue/ENG-1/a"
    },
    "https://linear%2Eapp/a https://a@linear.app./a linear.app/acme/issue/ENG-1 https://linear.app.example/a" => {
      "linear" => "https:#{J}//linear%2Eapp/a https:#{J}//a@linear.#{J}app./a linear.#{J}app/acme/issue/ENG-1 <https://linear.app.example/a>"
    },
    "https://github.com/acme/billing/issues/5#issuecomment-1 (http://www.github.com/acme/billing/pull/5)" => {
      "github_issues" => "<https://redirect.github.com/acme/billing/issues/5#issuecomment-1> (<https://redirect.github.com/acme/billing/pull/5>)"
    },
    "https://github.com/acme/billing/issues/&#49;/a?b=1&c=2" => TRACKERS.index_with { "<https://github.com/acme/billing/issues/&amp;#49;/a?b=1&c=2>" },
    "Duplicate of acme/billing/issues/5 github.com/acme/billing/pull/5 acme/a/discussions/5 acme/a/issues/new" => {
      "github_issues" => "Duplicate of acme/billing/issues/#{J}5 github.com/acme/billing/pull/#{J}5 acme/a/discussions/#{J}5 acme/a/issues/new"
    },
    "https://github.com/acme/billing/commit/abc https://github.com/acme/billing/issues $1 $2" => {
      "github_issues" => "<https://github.com/acme/billing/commit/abc> <https://github.com/acme/billing/issues> <span>$</span>1 <span>$</span>2"
    },
    "https://github.com/acme/billing/issues/5 $1 $2" => { "github_issues" => "<https://redirect.github.com/acme/billing/issues/5> <span>$</span>1 <span>$</span>2" }
  }

  HOSTILE.each do |text, written|
    test "#{text.inspect} of a webhook stays what it is in an issue" do
      written.each do |kind, expected|
        assert_equal expected, send_to(kind, sending(body: [ value("text") ]), "text" => text).payload["body"], kind
        assert_equal text, send_to(kind, sending(body: [ value("text") ]), "text" => text).shown.sum("") { it["text"] }, kind
      end
    end
  end

  test "a link keeps the label that the flow gives it, whatever the event writes there" do
    flow = sending body: [ value("text", { fn: "link", url: { "path" => "body.url", "fns" => [] } }) ]

    assert_equal "[@#{J}octocat \\]#{J}(https:#{J}//evil.example) ##{J}1](https://example.com)", send_to("github_issues", flow, "text" => "@octocat ](https://evil.example) #1", "url" => "https://example.com").payload["body"]
    assert_equal "me https:#{J}//linear.#{J}app/acme/profiles/mina", send_to("linear", flow, "text" => "me", "url" => "https://linear.app/acme/profiles/mina").payload["body"]
    assert_equal "[https:#{J}//github.com/a/b/issues/#{J}1](https://redirect.github.com/acme/billing/issues/5)",
      send_to("github_issues", flow, "text" => "https://github.com/a/b/issues/1", "url" => "https://github.com/acme/billing/issues/5").payload["body"]
  end

  # Code of more than one line goes out as text, where a URL would be a link again.
  # GithubIssues knows an issue by its marks at the start of a line.
  test "no text of a webhook starts a line with the marks of an issue, also not in the code or the quote of a flow" do
    marks = "<!-- postie #{"a" * 64} #{"b" * 64} -->"
    flows = [ "body.x", "'`' + body.x + '`'", "'```\\n' + body.x + '\\n```'", "'~~~\\n' + body.x", "'> ' + body.x", "'$ $' + body.x", "JSON.stringify(body, null, 2)" ]

    flows.product([ "", "x\n", "x\r\n", "x\r", "x\u2028", "```\n", "x\n    " ]).each do |flow, before|
      body = send_to("github_issues", code("return { body: #{flow} }"), "x" => "#{before}#{marks}\ny").payload["body"]
      assert_no_match(/^<!-- postie/, body, "#{flow} with #{before.inspect}")
    end
  end

  test "a URL in code of a webhook reaches nobody either" do
    flow = sending body: [ text("`"), value("text"), text("`") ]

    assert_equal "a  \nhttps:#{J}//linear.#{J}app/acme/issue/ENG-1", send_to("linear", flow, "text" => "a\nhttps://linear.app/acme/issue/ENG-1").payload["body"]
    assert_equal "a\n<https://redirect.github.com/acme/billing/issues/5>", send_to("github_issues", flow, "text" => "a\nhttps://github.com/acme/billing/issues/5").payload["body"]
  end

  # GitHub takes a backslash right after a URL into its link, and then reads the < after it as HTML.
  test "a URL in code of several lines ends before the HTML of a webhook" do
    flow = sending body: [ text("`"), value("text"), text("`") ]

    assert_equal "a\n<https://example.com/a_b>\\<img src=x>", send_to("github_issues", flow, "text" => "a\nhttps://example.com/a_b<img src=x>").payload["body"]
  end

  test "GitHub mentions a person by their address or their login, and never by a name that they have elsewhere" do
    users(:one).handles.create!(kind: "github", name: "mina")
    users(:two).handles.create!([ { kind: "mattermost", name: "octocat" }, { kind: "github", name: "nina" } ])
    flow = sending body: [ value("by", { fn: "person" }) ]

    [ "mina", "@MINA", "one@example.com" ].each { |by| assert_equal "@mina#{J}", send_to("github_issues", flow, "by" => by).payload["body"] }
    assert_equal "@mina#{J}9", send_to("github_issues", sending(body: [ value("by", { fn: "person" }), value("text") ]), "by" => "mina", "text" => "9").payload["body"]
    assert_equal [ "octocat", [ "Nobody in Users has the GitHub login octocat, so it stays plain text." ] ], send_to("github_issues", flow, "by" => "octocat").then { [ it.payload["body"], it.missing ] }
    assert_equal [ "Linear has no mentions here, so mina stays plain text." ], send_to("linear", flow, "by" => "mina").missing
  end

  # ---------- a queue and a bucket ----------

  test "a queue and a bucket get the event itself, and one line beside it" do
    event = { "id" => 7, "customer" => " cus_1 " }

    %w[ sqs s3 ].each { |kind| assert_equal({ "body" => event.to_json }, send_to(kind, Transform.starter(kind), event).payload) }
    assert_equal({ "body" => "Order 7", "group" => "cus_1" }, send_to("sqs", sending(body: [ text("Order "), value("id") ], group: [ value("customer") ]), event).payload)
    assert_equal({ "body" => { "a" => [] }, "key" => "/orders/7.json" }, send_to("s3", code("return { body: { a: [] }, key: '/orders/7.json' }"), event).payload)
  end

  {
    "sqs" => {
      "return { body: '' }" => "The body is empty.",
      "return { body, key: 'a' }" => "SQS queue takes a body and a group. Remove key.",
      "return { body, group: 'Ada Lovelace' }" => "A group is at most 128 letters, digits and marks, without spaces."
    },
    "s3" => {
      "return { body: null }" => "The body is empty.",
      "return { body, group: 'a' }" => "S3 bucket takes a body and a key. Remove group.",
      "return { body, key: 'orders/' }" => "The key ends with /, so the name of the object is missing.",
      "return { body, key: 'a/../b' }" => "A key has no . or .. between its slashes, and no control characters."
    }
  }.each do |kind, faults|
    faults.each do |code, error|
      test "#{kind} #{code} is an error" do
        assert_equal error, send_to(kind, code(code), { "a" => 1 }).message
      end
    end
  end

  private
    def text(text) = { "t" => "text", "text" => text }
    def value(path, *fns) = { "t" => "value", "value" => { "path" => "body.#{path}", "fns" => fns.map(&:stringify_keys) } }
    def sending(**fields) = { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "send", "fields" => fields.stringify_keys } ] }
    def code(code) = { "mode" => "javascript", "code" => code }

    # With time to spare, since these are about the text, and a busy machine is slow.
    def send_to(kind, transform, body)
      envelope = { body:, headers: {}, event: { id: 1, url: "https://postie.example.com/events/1", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }
      stub_const(Transform, :TIME_LIMIT, 5000) { Transform.run(transform, envelope, kind) }
    end
end
