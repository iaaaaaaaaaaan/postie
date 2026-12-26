require "test_helper"

# What each kind that takes a message gets: the same text, in its own syntax, and nothing that a webhook wrote as markup.
class Transform::MessagesTest < ActiveSupport::TestCase
  KINDS = %w[ discord mail ]
  J = "\u2060" # shows nothing, and keeps characters apart

  test "a flow says the same in every kind, each in its own syntax" do
    flow = sending text("Deployed *"), value("body.app"), text("* by "), value("body.by", { fn: "person" }), text(" at "), value("body.at", { fn: "localTime" }), text("\n_See_ "), value("body.title", link("body.url")), text(" ~old~ `v1`")
    event = envelope("app" => "billing-api", "by" => "mina", "at" => "2026-12-11T09:30:00Z", "title" => "Fix it", "url" => "https://example.com/1?a=1&b=2")
    mention_mina

    assert_equal({
      "discord" => "Deployed **billing-api** by <@80351110224678912> at <t:1796981400:f>\n*See* [Fix it](<https://example.com/1?a=1&b=2>) ~~old~~ `v1`",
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

  test "Discord pings only whom the flow mentions, whatever the text says" do
    mention_mina
    flow = sending value("body.by", { fn: "person" }), value("body.text")
    event = ->(by) { envelope("by" => by, "text" => " <@123456789012345678> @everyone @room") }

    assert_equal({ "users" => [ "80351110224678912" ] }, send_to("discord", flow, event.("mina")).payload["allowed_mentions"])
    assert_equal({ "parse" => [] }, send_to("discord", flow, event.("sora")).payload["allowed_mentions"])
  end

  # What each chat would take for a mention. Discord also gets allowed_mentions.
  PINGS = { "slack" => /<[!@#]/, "discord" => /(?<!\\)@(everyone|here)|(?<!\\)<[@#]/ }

  test "no text of a webhook pings in a label or in code" do
    event = envelope("text" => "@everyone @here @channel @all @room @mina <!channel> <@U04MINA> <@&9>", "url" => "https://example.com")
    mention_mina

    PINGS.each do |kind, ping|
      flow = sending(value("body.text", link("body.url")), text(" *"), value("body.text"), text("*"))
      [ flow, code("return { text: body.text }"), code("return { text: #{kind}.link(body.url, body.text) }") ].each do |transform|
        sent = send_to(kind, transform, event)
        assert_instance_of Transform::Sent, sent, "#{kind} #{sent.inspect}"
        assert_no_match ping, text_of(sent), kind
      end
    end
  end

  test "code cannot turn off what keeps a message safe" do
    outcome = Transform.run({ "mode" => "javascript", "code" => "return { text: 'a', allowed_mentions: {} }" }, envelope({}), "discord")

    assert_equal "Discord takes text. Remove allowed_mentions.", outcome.message
  end

  test "code writes an event's text as it is with the text helper, and cannot ping with it either way" do
    event = envelope("title" => "*a* @everyone <@1>")

    assert_equal "\\*a\\* \\@everyone \\<\\@1>", text_of(send_to("discord", code("return { text: discord.text(body.title) }"), event))
    assert_equal "**a** \\@everyone \\<\\@1>", text_of(send_to("discord", code("return { text: body.title }"), event))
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

  test "every kind has the text helper, so code can move between them" do
    (KINDS + [ "slack" ]).each do |kind|
      sent = send_to(kind, { "mode" => "javascript", "code" => "return { text: `A ${#{kind}.text(body.title)}` }" }, envelope("title" => "plain title"))
      assert_equal "A plain title", sent.shown ? sent.shown.sum("") { it["text"] } : sent.payload["text"], kind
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
    mention_mina
    event = envelope("title" => "Go", "url" => "https://example.com/1", "marks" => "<@*", "by" => "mina")
    ends = ->(kind, part, rooms) do
      sent = rooms.map { |room| send_to(kind, sending(text(". " * ((LIMITS[kind] - room) / 2)), part, text("\n#{"z" * 100}")), event) }
      sent.map { |one| text_of(one).sub(/\A(\. )*/, "").sub(/\nz*…\z/, "") }.uniq - [ ".…" ]
    end

    {
      text("👩‍👩‍👧🇰🇷👍🏽e\u0301") => %W[ 👩‍👩‍👧… 👩‍👩‍👧🇰🇷… 👩‍👩‍👧🇰🇷👍🏽… 👩‍👩‍👧🇰🇷👍🏽e\u0301… 👩‍👩‍👧🇰🇷👍🏽e\u0301 ],
      value("body.url") => [ "…", "<https://example.com/1>…", "<https://example.com/1>" ],
      value("body.title", link("body.url")) => [ "G…", "Go…", "Go", "[Go](<https://example.com/1>)…", "[Go](<https://example.com/1>)" ],
      value("body.by", { fn: "person" }) => [ ".… <@80351110224678912>", "<@80351110224678912>…", "<@80351110224678912>" ],
      text("*Go*") => [ "…", "**G…**", "**Go…**", "**Go**" ],
      value("body.marks") => [ "\\<…", "\\<\\@…", "\\<\\@\\*…", "\\<\\@\\*" ]
    }.each { |part, expected| assert_equal expected, ends.("discord", part, 0..45) }

    {
      value("body.url") => [ "https://example.com/1…", "https://example.com/1" ],
      value("body.title", link("body.url")) => [ "Go…", "Go", "<https://example.com/1|Go>…", "<https://example.com/1|Go>" ],
      text("```\nGo\n```") => [ "…", "```\nGo…```", "```\nGo\n```…", "```\nGo\n```" ],
      text("*Go*") => [ "*G…*", "*Go…*", "*Go*" ],
      text("2 * 3 * 4") => [ "2 *…", "2 * 3…", "2 * 3 * 4…", "2 * 3 * 4" ],
      value("body.marks") => [ "&lt;@…", "&lt;@*" ]
    }.each { |part, expected| assert_equal expected, ends.("slack", part, (0..45).step(3)) }
  end

  test "a cut tells everyone whom the rest mentions, however many the start does, and fails in words when they leave no room" do
    100.times { |i| User.create!(email_address: "person#{i}@example.com").handles.create!([ { kind: "github", name: "p#{i}" }, { kind: "discord", name: (80351110224678000 + i).to_s } ]) }
    said = ->(before, after) do
      people = [ *0...before, nil, *before...(before + after) ].map { |i| i ? value("body.p#{i}", { fn: "person" }) : text("-" * 3_000) }
      send_to("discord", sending(*people), envelope((0..99).to_h { [ "p#{it}", "p#{it}" ] }))
    end

    sent = said.(25, 1)
    assert_equal 26, sent.payload["allowed_mentions"]["users"].size
    assert_match(/-… <@80351110224678025>\z/, text_of(sent))
    assert_equal 40, said.(0, 40).payload["allowed_mentions"]["users"].size
    assert_match(/\AThe message is too long\. Discord takes at most 2,000 characters/, said.(0, 100).message)
  end

  # postie reads only the start of such a text. A \u0001 of a webhook is no marker.
  test "a message far over the limit still closes what it opened, and says whom the rest mentions" do
    mention_mina
    event = envelope("log" => "\u0001#{"a" * 5_000_000}", "by" => "mina")

    { "discord" => [ "*", "*", "**aaa", "aaa…** <@80351110224678912>" ], "slack" => [ "```\n", "\n```", "```\naaa", "aaa…``` <@U04MINA>" ] }.each do |kind, (opens, closes, first, last)|
      sent = send_to(kind, sending(text(opens), value("body.log"), text("#{closes}\n"), value("body.by", { fn: "person" })), event, large: true)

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
  end

  # ---------- bursts ----------

  test "a burst is one message in every kind: the first line of each event, in the syntax of the kind" do
    mention_mina
    flow = sending text("*"), value("body.title", link("body.url")), text("* for "), value("body.by", { fn: "person" }), text("\nmore")
    events = [ envelope("title" => "a_b", "url" => "https://example.com/1", "by" => "mina"), envelope("title" => "c", "url" => "https://example.com/2", "by" => "sora") ]
    bundles = KINDS.to_h { [ it, bundle_to(it, flow, events) ] }

    assert_equal({
      "discord" => "2 events from GitHub in 1 min:\n• **[a\\_b](<https://example.com/1>)** for <@80351110224678912>\n• **[c](<https://example.com/2>)** for sora",
      "mail" => "• a_b (https://example.com/1) for mina\n• c (https://example.com/2) for sora"
    }, bundles.transform_values { written(it) })
    assert_equal "2 events from GitHub in 1 min", bundles["mail"]["subject"]
    assert_equal({ "users" => [ "80351110224678912" ] }, bundles["discord"]["allowed_mentions"])
  end

  test "a burst of long messages keeps to the limit of every kind, and counts the events that it does not list" do
    events = [ envelope("title" => "*" * 600, "url" => "https://example.com/#{"a" * 600}") ] * 50
    bundles = KINDS.to_h { [ it, bundle_to(it, sending(value("body.title", link("body.url"))), events) ] }
    listed = bundles.transform_values { |payload| rows(payload).grep(/\A•/).size }

    assert_equal({ "discord" => 3, "mail" => 10 }, listed)
    bundles.each { |kind, payload| assert_equal "…and #{50 - listed[kind]} more", rows(payload).last, kind }
    assert_operator bundles["discord"]["content"].size, :<=, 2_000
  end

  test "a burst mentions everyone whom its events mention, once, also where there is no room for that" do
    people = { "mina" => "80351110224678912", "jun" => "80351110224678913", "sora" => "80351110224678914" }
    people.each_with_index { |(name, id), i| User.create!(email_address: "#{name}#{i}@example.com").handles.create!([ { kind: "github", name: }, { kind: "discord", name: id }, { kind: "slack", name: "U#{id}" } ]) }
    flow = sending value("body.text"), text("\ncc "), value("body.by", { fn: "person" })
    events = [ *[ "short", "long " * 2_000 ].map { envelope("text" => it, "by" => "mina") }, *[ envelope("text" => "a", "by" => "jun") ] * 9, envelope("text" => "b", "by" => "sora"), envelope("text" => "b", "by" => "mina") ]

    payload = bundle_to("discord", flow, events)
    lines = payload["content"].lines(chomp: true)
    assert_equal [ "• short <@80351110224678912>", "• a <@80351110224678913>" ], [ lines[1], lines[3] ]
    assert_match(/\A• long [^…]*… <@80351110224678912>\z/, lines[2])
    assert_equal "…and 3 more <@80351110224678914>", lines.last
    assert_equal people.values.sort, payload["allowed_mentions"]["users"].sort

    assert_equal "…and 3 more <@U80351110224678914>", bundle_to("slack", flow, events)["text"].lines.last
  end

  test "a stray backtick or fence takes no mention out of a burst or a cut message for Slack" do
    mention_mina
    flow = sending value("body.a"), text(" by "), value("body.by", { fn: "person" }), text(": "), value("body.b")

    [ [ "Stop `Invoice::Charge#per", "Use `with_lock` around it" ], [ "```\nbin/rails", "```\nTraceback\n```" ] ].each do |a, b|
      event = envelope("a" => a, "b" => b, "by" => "mina")

      assert_includes bundle_to("slack", flow, [ event ] * 2)["text"], "<@U04MINA>"
      assert_includes text_of(send_to("slack", flow, event.deep_merge(body: { "b" => b + "\nmore" * 10_000 }))), "<@U04MINA>"
    end
  end

  test "a line of a burst mentions as many people as its event does" do
    30.times { |i| User.create!(email_address: "person#{i}@example.com").handles.create!([ { kind: "github", name: "p#{i}" }, { kind: "slack", name: "U#{100 + i}" } ]) }
    flow = sending text("Reviewers\n"), *Array.new(30) { value("body.p#{it}", { fn: "person" }) }
    event = envelope((0..29).to_h { [ "p#{it}", "p#{it}" ] })

    assert_equal 30, bundle_to("slack", flow, [ event ] * 2)["text"].scan(/<@U\d+>/).uniq.size
  end

  test "a burst with more people than a message has room for still fits" do
    100.times { |i| User.create!(email_address: "person#{i}@example.com").handles.create!([ { kind: "github", name: "p#{i}" }, { kind: "discord", name: (80351110224678000 + i).to_s } ]) }
    flow = sending(*Array.new(100) { value("body.#{it}", { fn: "person" }) })
    payload = bundle_to("discord", flow, [ envelope((0..99).to_h { [ it.to_s, "p#{it}" ] }) ] * 12)

    assert_operator payload["content"].size, :<=, 2_000
    assert_match(/\A12 events from GitHub in 1 min:\n…and 12 more( <@\d+>){20}\z/, payload["content"])
  end

  test "a line that is too long is cut beside a mention, a link or a URL, never inside, and guesses no person" do
    mention_mina
    flow = sending value("body.text"), text(" "), value("body.by", { fn: "person" }), text(" "), value("body.title", link("body.url")), text(" "), value("body.url")
    (200..305).step(5) do |size|
      event = envelope("text" => "a" * size, "by" => "mina", "title" => "Fix the build", "url" => "https://example.com/#{"b" * 20}")

      bundle = written(bundle_to("discord", flow, [ event ] * 2))
      assert_equal 2, bundle.scan("<@80351110224678912>").size, size
      assert_equal 2, bundle.scan("<@").size, size
      assert_equal bundle.scan("](").size, bundle.scan(%r{\[[^\]]+\]\(<[^>]+>\)}).size, size
      assert_empty bundle.scan(%r{https://example\.com/b*}).uniq - [ event[:body]["url"] ], size
    end
  end

  test "the events that a burst does not list take no memory of the transform" do
    styled = Array.new(300) { |k| { "t" => "text", "text" => "*", "bold" => k.odd? } }

    payload = stub_const(Transform, :TIME_LIMIT, 5000) { Transform.bundle([ styled ] * 2_000, "discord", source: "GitHub", seconds: 60) }
    assert_match(/\A2000 events from GitHub .*…and 199\d more\z/m, payload["content"])
  end

  test "a burst mentions nobody by a name that two people have" do
    mention_mina
    users(:two).handles.create!([ { kind: "github", name: "u04mina" }, { kind: "discord", name: "555555555555555555" } ])
    flow = sending value("body.by", { fn: "person" }), text(" pushed")

    assert_equal [ "• U04MINA pushed", "• U04MINA pushed" ], rows(bundle_to("discord", flow, [ envelope("by" => "U04MINA") ] * 2))[1..]
    assert_match "<@80351110224678912>", rows(bundle_to("discord", flow, [ envelope("by" => "no-password@example.com") ] * 2))[1]
  end

  test "no text of a webhook has an effect in a burst either" do
    texts = [ *HOSTILE.keys, "@everyone @here @channel @all @room @mina <!channel> <@U04MINA> <@&9>", "#{"a" * 290} @everyone @mina <!channel> https://evil.example/#{"b" * 50}" ]
    mention_mina

    PINGS.each do |kind, ping|
      [ [ value("body.text") ], [ value("body.text", link("body.url")) ] ].each do |parts|
        texts.each do |text|
          payload = bundle_to(kind, sending(*parts), [ envelope("text" => text, "url" => "https://example.com") ] * 12)

          assert_no_match ping, written(payload), "#{kind} #{text}"
          assert_equal({ "parse" => [] }, payload["allowed_mentions"]) if kind == "discord"
        end
      end
    end

    HOSTILE.each do |text, kinds|
      kinds.each { |kind, expected| assert_equal "• #{expected.lines.first.strip}", rows(bundle_to(kind, sending(value("body.text")), [ envelope("text" => text) ] * 2))[1], kind }
    end
  end

  # The line of a bundle for Slack is read from the markup of its message.
  test "no text of a webhook makes a link in a burst for Slack" do
    [ *HOSTILE.keys, "<https://evil.example|Click>", "&lt;https://evil.example|Click&gt;", "a|b>c<https://evil.example|Click>" ].each do |text|
      event = envelope("text" => text, "url" => "https://example.com")
      { value("body.text") => [], value("body.text", link("body.url")) => [ "<https://example.com" ] }.each do |part, links|
        message = send_to("slack", sending(part), event).payload["text"]
        bundle = bundle_to("slack", sending(part), [ event ] * 2)["text"]

        assert_equal "• #{message.strip}", bundle.lines[1].strip, text unless text.include?("\n")
        assert_equal links, bundle.scan(/<[^|>]*/).uniq, text
      end
    end
    assert_no_match(/<https:..evil/, bundle_to("slack", sending(value("body.text")), [ envelope("text" => "#{"a" * 290} <https://evil.example|Click>") ] * 2)["text"])
  end

  # ---------- people ----------

  test "a mention finds a person by any handle or their address, and says why it stays plain text" do
    mention_mina
    users(:two).handles.create!(kind: "github", name: "jun")
    flow = sending value("body.by", { fn: "person" })

    [ "mina", "MINA", "@mina", "U04MINA", "no-password@example.com" ].each do |by|
      assert_equal [ "<@80351110224678912>", [] ], send_to("discord", flow, envelope("by" => by)).then { [ text_of(it), it.missing ] }, by
      assert_equal "<@U04MINA>", send_to("slack", flow, envelope("by" => by)).payload["text"]
    end
    assert_equal [ "sora", [ "Nobody in Users has the handle sora, so it stays plain text." ] ], send_to("discord", flow, envelope("by" => "sora")).then { [ text_of(it), it.missing ] }
    assert_equal [ "jun", [ "jun has no Discord user ID in Users, so it stays plain text." ] ], send_to("discord", flow, envelope("by" => "jun")).then { [ text_of(it), it.missing ] }
    assert_equal [ "mina", [ "Mail has no mentions here, so mina stays plain text." ] ], send_to("mail", flow, envelope("by" => "mina")).then { [ text_of(it), it.missing ] }

    users(:no_password).deactivate
    assert_equal [ "mina", [ "mina is deactivated in Users, so it stays plain text." ] ], send_to("discord", flow, envelope("by" => "mina")).then { [ text_of(it), it.missing ] }
  end

  FROM_GITHUB = { "x-github-event" => "pull_request" }

  test "a name that two people have in two places reaches the one that a GitHub event means, and nobody in any other event" do
    mention_mina
    { "github" => "u04mina", "slack" => "U04BOB", "discord" => "555555555555555555" }.each { |kind, name| users(:two).handles.create!(kind:, name:) }
    fits = { users(:no_password) => "Slack member ID", users(:two) => "GitHub login" }.sort_by { |user, _| user.id }.map { |user, name| "the #{name} of #{user.email_address}" }
    why = "U04MINA is #{fits.join(" and ")}, so it stays plain text."

    { "slack" => "<@U04BOB>", "discord" => "<@555555555555555555>" }.each do |kind, mention|
      [ sending(value("body.by", { fn: "person" })), code("return { text: #{kind}.person(body.by) }") ].each do |transform|
        assert_equal mention, text_of(send_to(kind, transform, envelope({ "by" => "U04MINA" }, FROM_GITHUB))), kind
        assert_equal [ "U04MINA", [ why ] ], send_to(kind, transform, envelope("by" => "U04MINA")).then { [ text_of(it), it.missing ] }, kind
      end
    end
  end

  test "a name that two people have still reaches neither after one of them is deactivated" do
    mention_mina
    users(:two).handles.create!([ { kind: "github", name: "u04mina" }, { kind: "discord", name: "555555555555555555" } ])
    flow = sending value("body.by", { fn: "person" })

    users(:two).deactivate
    assert_equal "U04MINA", text_of(send_to("discord", flow, envelope("by" => "U04MINA")))

    users(:two).reactivate
    users(:no_password).deactivate
    assert_equal "U04MINA", text_of(send_to("discord", flow, envelope("by" => "U04MINA")))
    assert_equal "<@555555555555555555>", text_of(send_to("discord", flow, envelope({ "by" => "U04MINA" }, FROM_GITHUB)))
  end

  test "nobody is mentioned by a handle that the value of a GitHub event cannot be" do
    mention_mina
    flow = sending value("body.by", { fn: "person" })

    assert_equal [ "U04MINA", [ "Nobody in Users has the GitHub login U04MINA, so it stays plain text." ] ], send_to("discord", flow, envelope({ "by" => "U04MINA" }, FROM_GITHUB)).then { [ text_of(it), it.missing ] }
    assert_equal "<@80351110224678912>", text_of(send_to("discord", flow, envelope({ "by" => "no-password@example.com" }, FROM_GITHUB)))
  end

  test "a person who has one name in two places is still one person" do
    mention_mina
    users(:no_password).handles.find_by!(kind: "github").update!(name: "u04mina")

    assert_equal [ "<@80351110224678912>", [] ], send_to("discord", sending(value("body.by", { fn: "person" })), envelope("by" => "U04MINA")).then { [ text_of(it), it.missing ] }
  end

  test "the editor and Users call the id of a person the same" do
    github = JSON.parse(Transform::Engine.new(source: Transform::SOURCE, time_limit: 1000, memory_limit: 32.megabytes).evaluate("JSON.stringify(PostieEdges.sources.github.people)")[:json])
    assert_equal({ "kind" => "github", "called" => Handle::GITHUB.label }, github)

    labels = JSON.parse(Transform::Engine.new(source: Transform::SOURCE, time_limit: 1000, memory_limit: 32.megabytes).evaluate("JSON.stringify(PostieEdges.destinations)")[:json])
    kinds = Destination.kinds.index_by(&:kind)

    assert_equal kinds.keys.sort, labels.keys.sort
    assert_equal kinds.transform_values { it.handle&.label }, labels.to_h { |kind, entry| [ kind, entry["mentions"] ] }
  end

  private
    def text(text) = { "t" => "text", "text" => text }
    def value(path, *fns) = { "t" => "value", "value" => { "path" => path, "fns" => fns.map(&:stringify_keys) } }
    def link(path) = { fn: "link", url: { "path" => path, "fns" => [] } }
    def sending(*parts, **fields) = { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "text" => parts, **fields.stringify_keys } } ] }
    def code(code) = { "mode" => "javascript", "code" => code }
    def envelope(body, headers = {}) = { body:, headers:, event: { id: 1, url: "https://postie.example.com/events/1", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }

    # With time to spare, since these are about the text, and a busy machine is slow.
    def send_to(kind, transform, envelope, **)
      stub_const(Transform, :TIME_LIMIT, 5000) { Transform.run(transform, envelope, kind, **) }
    end

    # The payload of one message for these events.
    def bundle_to(kind, transform, envelopes)
      lines = envelopes.uniq.to_h { [ it, send_to(kind, transform, it, line: true).line ] }

      stub_const(Transform, :TIME_LIMIT, 5000) { Transform.bundle(lines.values_at(*envelopes), kind, source: "GitHub", seconds: 60) }
    end

    def text_of(sent)
      assert_instance_of Transform::Sent, sent, sent.inspect
      written(sent.payload)
    end

    def written(payload) = payload["content"] || payload["text"]
    def rows(payload) = written(payload).split("\n")

    # The text as a reader sees it, by the pieces that the preview shows.
    def seen(sent) = sent.shown.map { it["text"] }.join

    def mention_mina
      { "github" => "mina", "slack" => "U04MINA", "discord" => "80351110224678912" }
        .each { |kind, name| users(:no_password).handles.create!(kind:, name:) }
    end
end
