require "test_helper"

# What each kind that takes a message gets: the same text, in its own syntax, and nothing that a webhook wrote as markup.
class Transform::MessagesTest < ActiveSupport::TestCase
  KINDS = %w[ discord mail ]
  J = "\u2060" # shows nothing, and keeps characters apart
  MINA = { "slack" => "U04MINAPRK", "discord" => "80351110224678912" }

  test "a flow says the same in every kind, each in its own syntax" do
    flow = sending text("Deployed *"), value("body.app"), text("* by "), value("body.by"), text(" at "), value("body.at", { fn: "localTime" }), text("\n_See_ "), value("body.title", link("body.url")), text(" ~old~ `v1`")
    event = envelope("app" => "billing-api", "by" => "mina", "at" => "2026-12-11T09:30:00Z", "title" => "Fix it", "url" => "https://example.com/1?a=1&b=2")

    assert_equal({
      "discord" => "Deployed **billing-api** by mina at <t:1796981400:f>\n*See* [Fix it](<https://example.com/1?a=1&b=2>) ~~old~~ `v1`",
      "mail" => "Deployed billing-api by mina at 2026-12-11 09:30 UTC\nSee Fix it (https://example.com/1?a=1&b=2) old v1"
    }, KINDS.to_h { [ it, text_of(send_to(it, flow, event)) ] })
  end

  # What a webhook could write to ping people or to look like something else, and how it goes out.
  HOSTILE = {
    "@everyone @here" => { "discord" => "\\@everyone \\@here" },
    "<@123> <@&9> <#5>" => { "discord" => "\\<\\@123> \\<\\@&9> \\<#5>" },
    "*a* _b_ ~c~ `d` ||e||" => { "discord" => "\\*a\\* \\_b\\_ \\~c\\~ \\`d\\` \\|\\|e\\|\\|", "mail" => "*a* _b_ ~c~ `d` ||e||" },
    "[a](https://evil.example)" => { "discord" => "\\[a\\](<https://evil.example>)" },
    "![a](b) !https://evil.example" => { "discord" => "!\\[a\\](b) \\!<https://evil.example>" },
    "https://x.example|@channel" => { "discord" => "<https://x.example%7C@channel>" },
    "https://x.example/\u0007[a](https://evil.example)" => { "discord" => "<https://x.example/%07[a](https://evil.example)>" },
    "https://x.example/a*b\\c`d{e}^f~g~~h" => { "discord" => "<https://x.example/a%2Ab%5Cc%60d%7Be%7D%5Ef~g%7E~h>" },
    "# a\n> b\n- c\n1. d\n  ===" => { "discord" => "\\# a\n\\> b\n\\- c\n1\\. d\n  #{J}===" },
    "a\n    b\n\tc" => { "discord" => "a\n#{"\u00a0" * 4}b\n\u00a0c" },
    "C:\\temp \\* &lt;" => { "discord" => "C:\\\\temp \\\\\\* &lt;" }
  }

  HOSTILE.each do |text, written|
    test "#{text.inspect} of a webhook stays what it is" do
      written.each do |kind, expected|
        assert_equal expected, text_of(send_to(kind, sending(value("body.text")), envelope("text" => text))), kind
      end
      KINDS.each { |kind| assert_equal text, seen(send_to(kind, sending(value("body.text")), envelope("text" => text))), kind }
    end
  end

  test "a webhook cannot end the label of a link early, or put a link or an image into it" do
    flow = sending value("body.text", link("body.url"))
    event = envelope("text" => "](https://evil.example)![x](https://evil.example/a.png) a@b.example\nwww.evil.example", "url" => "https://example.com/(a)")
    label = "\\]#{J}(https:#{J}//evil.example)!\\[x\\]#{J}(https:#{J}//evil.example/a.png) a\\@#{J}b.example w#{J}ww.evil.example"

    assert_equal "[#{label}](<https://example.com/%28a%29>)", text_of(send_to("discord", flow, event))
  end

  test "a URL cannot close the style around it, and let a link of its own out" do
    { "*" => "**", "~" => "~~" }.each do |typed, mark|
      event = envelope("text" => "https://x.example/#{mark}[Click](https://evil.example)")
      written = text_of(send_to("discord", sending(text(typed), value("body.text"), text(typed)), event))

      assert_equal [ 0, written.length - 2 ], (0...written.length).select { written[it, 2] == mark }, written
    end
  end

  # What each chat would take for a mention. Discord also gets allowed_mentions.
  PINGS = { "slack" => /<[!@#]/, "discord" => /(?<!\\)@(everyone|here)|(?<!\\)<[@#]/ }

  test "no text of a webhook pings in the label of a link or in a style" do
    event = envelope("text" => "@everyone @here @channel @all @room @mina <!channel> <@U04MINAPRK> <!subteam^S0614TZR7> <@80351110224678912> <@&9>", "url" => "https://example.com")

    PINGS.each do |kind, ping|
      assert_no_match ping, text_of(send_to(kind, sending(value("body.text", link("body.url")), text(" *"), value("body.text"), text("*")), event)), kind
    end
  end

  # ---------- typed text ----------

  {
    "*a* and *b c*" => "**a** and **b c**",
    "**a** ~~b~~" => "**a** ~~b~~",
    "*a _b_ c*" => "**a *b* c**",
    "snake_case_name 2*3*4 a * b * c" => "snake\\_case\\_name 2\\*3\\*4 a \\* b \\* c",
    "*open, and _closed_" => "\\*open, and *closed*",
    "*a\nb*" => "\\*a\nb\\*",
    "`*a*` ``b``" => "`*a*` \\`\\`b\\`\\`",
    "*https://example.com/a_b_c*." => "**<https://example.com/a_b_c>**.",
    "(https://example.com/a), https://example.com/b_(c)." => "(<https://example.com/a>), <https://example.com/b_(c)>."
  }.each do |typed, written|
    test "the typed text #{typed.inspect} has the styles that a person means" do
      assert_equal written, text_of(send_to("discord", sending(text(typed)), envelope({})))
    end
  end

  test "where Discord has no code for a value, such as one of several lines, the value goes out as it would without the backticks" do
    event = envelope("log" => "a_b | `c`\nhttps://example.com/a_b?c=1|2")

    assert_equal text_of(send_to("discord", sending(value("body.log")), event)), text_of(send_to("discord", sending(text("`"), value("body.log"), text("`")), event))
  end

  test "a URL can be typed up to the value that ends it, and a style goes around values of several lines" do
    event = envelope("id" => 7, "text" => " a_b\n\nc ")

    assert_equal "<https://example.com/orders/7>.", text_of(send_to("discord", sending(text("https://example.com/orders/"), value("body.id"), text(".")), event))
    assert_equal " **a\\_b**\n\n**c** ", text_of(send_to("discord", sending(text("*"), value("body.text"), text("*")), event))
  end

  # ---------- limits ----------

  LIMITS = { "slack" => 4000, "discord" => 2000 }

  { "slack" => "Slack takes at most 4,000 characters", "discord" => "Discord takes at most 2,000 characters" }.each do |kind, words|
    test "#{words}, and the end of a longer message is cut" do
      most = LIMITS[kind]
      fits, over = [ most, most + 1 ].map { send_to(kind, sending(value("body.text")), envelope("text" => "a" * it)) }

      assert_equal [ "a" * most, nil ], [ text_of(fits), fits.cut ]
      assert_equal "#{"a" * (most - 1)}…", text_of(over)
      assert_equal "#{words}, so the end is cut. The whole message has #{ActiveSupport::NumberHelper.number_to_delimited(most + 1)}.", over.cut
    end
  end

  test "each & counts for Slack as the five characters that go out for it" do
    assert_equal "#{"&amp;" * 799}…", text_of(send_to("slack", sending(value("body.text")), envelope("text" => "&" * 801)))
  end

  # What is left of each of these as the room for it grows. Whom the rest mentions is still told, behind the "…".
  test "a cut leaves no half of a character, a URL, a link, a mention, a style or an escape" do
    event = envelope("title" => "Go", "url" => "https://example.com/1", "marks" => "<@*")
    ends = ->(kind, part, rooms) do
      sent = rooms.map { |room| send_to(kind, sending(text(". " * ((LIMITS[kind] - room) / 2)), part, text("\n#{"z" * 100}")), event) }
      sent.map { |one| text_of(one).sub(/\A(\. )*/, "").sub(/\nz*…\z/, "") }.uniq - [ ".…" ]
    end

    {
      text("👩‍👩‍👧🇰🇷👍🏽e\u0301") => %W[ 👩‍👩‍👧… 👩‍👩‍👧🇰🇷… 👩‍👩‍👧🇰🇷👍🏽… 👩‍👩‍👧🇰🇷👍🏽e\u0301… 👩‍👩‍👧🇰🇷👍🏽e\u0301 ],
      value("body.url") => [ "…", "<https://example.com/1>…", "<https://example.com/1>" ],
      value("body.title", link("body.url")) => [ "G…", "Go…", "Go", "[Go](<https://example.com/1>)…", "[Go](<https://example.com/1>)" ],
      call(MINA["discord"]) => [ ".… <@80351110224678912>", "<@80351110224678912>…", "<@80351110224678912>" ],
      text("*Go*") => [ "…", "**G…**", "**Go…**", "**Go**" ],
      value("body.marks") => [ "\\<…", "\\<\\@…", "\\<\\@\\*…", "\\<\\@\\*" ]
    }.each { |part, expected| assert_equal expected, ends.("discord", part, 0..45) }

    {
      value("body.url") => [ "https://example.com/1…", "https://example.com/1" ],
      value("body.title", link("body.url")) => [ "Go…", "Go", "<https://example.com/1|Go>…", "<https://example.com/1|Go>" ],
      call("S0614TZR7") => [ ".… <!subteam^S0614TZR7>", "<!subteam^S0614TZR7>…", "<!subteam^S0614TZR7>" ],
      text("```\nGo\n```") => [ "…", "```\nGo…```", "```\nGo\n```…", "```\nGo\n```" ],
      text("*Go*") => [ "*G…*", "*Go…*", "*Go*" ],
      text("2 * 3 * 4") => [ "2 *…", "2 * 3…", "2 * 3 * 4…", "2 * 3 * 4" ],
      value("body.marks") => [ "&lt;@…", "&lt;@*" ]
    }.each { |part, expected| assert_equal expected, ends.("slack", part, (0..45).step(3)) }
  end

  test "a cut tells everyone whom the rest mentions, however many the start does, and fails in words when they leave no room" do
    people = Array.new(100) { call((80351110224678000 + it).to_s) }
    said = ->(before, after) { send_to("discord", sending(*people.first(before), text("-" * 3_000), *people[before, after]), envelope({})) }

    sent = said.(25, 1)
    assert_equal 26, sent.payload["allowed_mentions"]["users"].size
    assert_match(/-… <@80351110224678025>\z/, text_of(sent))
    assert_equal 40, said.(0, 40).payload["allowed_mentions"]["users"].size
    assert_match(/\AThe message is too long\. Discord takes at most 2,000 characters/, said.(0, 100).message)
  end

  test "a stray backtick or fence takes no mention out of a cut message for Slack" do
    flow = sending value("body.a"), text(" by "), call(MINA["slack"]), text(": "), value("body.b")

    [ [ "Stop `Invoice::Charge#per", "Use `with_lock` around it" ], [ "```\nbin/rails", "```\nTraceback\n```" ] ].each do |a, b|
      assert_includes text_of(send_to("slack", flow, envelope("a" => a, "b" => b + "\nmore" * 10_000))), "<@U04MINAPRK>"
    end
  end

  # postie reads only the start of such a text. A \u0001 of a webhook is no marker.
  test "a message far over the limit still closes what it opened, and says whom the rest mentions" do
    event = envelope("log" => "\u0001#{"a" * 5_000_000}")

    { "discord" => [ "*", "*", "**aaa", "aaa…** <@80351110224678912>" ], "slack" => [ "```\n", "\n```", "```\naaa", "aaa…``` <@U04MINAPRK> <!subteam^S0614TZR7>" ] }.each do |kind, (opens, closes, first, last)|
      calls = [ MINA[kind], ("S0614TZR7" if kind == "slack") ].compact.map { call(it) }
      sent = send_to(kind, sending(text(opens), value("body.log"), text("#{closes}\n"), *calls), event, large: true)

      assert_equal [ first, last, LIMITS[kind] ], text_of(sent).then { [ it.first(first.size), it.last(last.size), it.size ] }
      assert_match(/, so the end is cut\. The whole message has more than 50,000\.\z/, sent.cut)
    end
  end

  test "a mail is not cut, and one that is too long fails in words" do
    assert_instance_of Transform::Sent, send_to("mail", sending(value("body.text")), envelope("text" => "a" * 50_000))
    [ 50_001, 200_000 ].each do |size|
      assert_equal "The message is too long. Mail takes at most 50,000 characters, and First characters shortens a long value.", send_to("mail", sending(value("body.text")), envelope("text" => "a" * size)).message
    end
  end

  test "a message without text is an error" do
    KINDS.each { |kind| assert_match(/ needs text, and the text is empty\.\z/, send_to(kind, sending(value("body.none"), text(" ")), envelope({})).message) }
  end

  # ---------- mail ----------

  test "a mail has the subject of the flow, or the first line of its text" do
    event = envelope("title" => "Deploy\nfailed", "long" => "é" * 300)

    assert_equal [ "Deploy failed", "Body" ], send_to("mail", sending(text("Body"), subject: [ value("body.title") ]), event).payload.values_at("subject", "text")
    assert_equal "*Not* bold", send_to("mail", sending(text("\n"), value("body.literal"), text("\nmore")), envelope("literal" => "*Not* bold")).payload["subject"]
    assert_equal "#{"é" * 199}…", send_to("mail", sending(value("body.long")), event).payload["subject"]
    assert_equal [ "Deploy failed now", "Deploy failed (https://example.com) now" ], send_to("mail", sending(value("body.title", link("body.url")), text(" now")), envelope("title" => "Deploy failed", "url" => "https://example.com")).payload.values_at("subject", "text")
  end

  # ---------- people ----------

  test "an ID that a person puts into a message calls whose it is, and nobody else, whatever the event says" do
    event = envelope("text" => " U04MINAPRK @U04MINAPRK <@U04MINAPRK> <@80351110224678913> 80351110224678913 @everyone")

    { "U04MINAPRK" => "<@U04MINAPRK>", "W012A3CDE" => "<@W012A3CDE>", "S0614TZR7" => "<!subteam^S0614TZR7>", "here" => "<!here>" }.each do |token, called|
      assert_equal "#{called} U04MINAPRK @U04MINAPRK &lt;@U04MINAPRK&gt; &lt;@80351110224678913&gt; 80351110224678913 @everyone", text_of(send_to("slack", sending(call(token), value("body.text")), event))
    end

    sent = send_to("discord", sending(call(MINA["discord"]), value("body.text")), event)
    assert_equal "<@80351110224678912> U04MINAPRK \\@U04MINAPRK \\<\\@U04MINAPRK> \\<\\@80351110224678913> 80351110224678913 \\@everyone", text_of(sent)
    assert_equal({ "users" => [ "80351110224678912" ] }, sent.payload["allowed_mentions"])
    assert_equal({ "parse" => [] }, send_to("discord", sending(value("body.text")), event).payload["allowed_mentions"])
  end

  test "a message is refused when a chat has nobody with such an ID" do
    { "slack" => [ "mina", "MINA", "u04minaprk", "@U04MINAPRK", "80351110224678912", "U04MINAPRK> <!channel", "constructor" ], "discord" => %w[ mina here U04MINAPRK 12345 80351110224678912x ], "mail" => %w[ here U04MINAPRK ] }.each do |kind, ids|
      title = kind.capitalize
      ids.each { assert_equal "@#{it} has no #{title} version. Remove it from the Send.", Transform.validate(sending(call(it)), kind), kind }
    end
    MINA.each { |kind, id| assert_nil Transform.validate(sending(call(id)), kind), kind }
  end

  private
    def text(text) = { "t" => "text", "text" => text }
    def value(path, *fns) = { "t" => "value", "value" => { "path" => path, "fns" => fns.map(&:stringify_keys) } }
    def link(path) = { fn: "link", url: { "path" => path, "fns" => [] } }
    def call(token) = { "t" => "token", "token" => token }
    def sending(*parts, **fields) = { "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "text" => parts, **fields.stringify_keys } } ] }
    def envelope(body) = { body:, headers: {}, event: { id: 1, url: "https://postie.example.com/events/1", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }

    # With time to spare, since these are about the text, and a busy machine is slow.
    def send_to(kind, transform, envelope, **)
      stub_const(Transform, :TIME_LIMIT, 5000) { Transform.run(transform, envelope, kind, **) }
    end

    def text_of(sent)
      assert_instance_of Transform::Sent, sent, sent.inspect
      sent.payload["content"] || sent.payload["text"]
    end

    # The text as a reader sees it, by the pieces that the preview shows.
    def seen(sent) = sent.shown.map { it["text"] }.join
end
