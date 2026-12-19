require "test_helper"
require "test_helpers/mail_test_helper"

class InboundMailTest < ActiveSupport::TestCase
  include MailTestHelper, ActiveJob::TestHelper

  EMPTY = { "cc" => nil, "reply_to" => nil, "date" => nil, "html" => nil, "attachments" => [] }

  setup { @source = mail_source }

  test "a mail becomes an event with what a message needs, and goes to the connections" do
    destination = Destination::Slack.create!(name: "deploys", webhook_url: "https://hooks.slack.com/services/T0/B0/a")
    connection = Connection.create!(source: @source, destination:, transform: sending("Hello"))

    mail = Mail.new(
      from: '"Ada, the admin" <ada@example.com>', to: [ @source.mail_address, "team@example.com" ], cc: "b@example.com", reply_to: "c@example.com",
      subject: "Déploiement terminé ✓", date: Time.utc(2026, 12, 19, 10), message_id: "<7@example.com>", "X-Priority": "1"
    )
    mail.text_part = Mail::Part.new(content_type: "text/plain; charset=UTF-8", body: "Très bien\r\nMerci")
    mail.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: "<p>Très bien</p>")
    mail.attachments["été.csv"] = "a,b\n"
    event = InboundMail.receive(mail.to_s).sole

    assert_equal({
      "from" => "ada@example.com", "from_name" => "Ada, the admin", "to" => "hidden@in.example.com, team@example.com", "cc" => "b@example.com",
      "reply_to" => "c@example.com", "date" => "2026-12-19T10:00:00Z", "subject" => "Déploiement terminé ✓",
      "text" => "Très bien\nMerci", "html" => "<p>Très bien</p>", "attachments" => [ { "name" => "été.csv", "type" => "text/csv", "size" => 4 } ]
    }, event.payload)
    assert_equal [ "MAIL", "Déploiement terminé ✓ · from ada@example.com", "<7@example.com>", "1" ], [ event.request_method, event.name, event.sender_id, event.headers["x-priority"] ]
    assert_equal [ connection ], event.deliveries.map(&:connection)
  end

  test "a mail that breaks the rules becomes an event all the same" do
    deep = (1..19).map { "--b#{it - 1}\r\nContent-Type: multipart/mixed; boundary=b#{it}\r\n\r\n" }.join + "--b19\r\n\r\ndeep"
    two = "--b\r\nContent-Type: text/plain\r\n\r\none\r\n--b\r\nContent-Type: text/plain\r\n\r\ntwo\r\n--b--"

    [
      [ "Latin that says nothing of itself", { Subject: "Caf\xE9 \x97 ferm\xE9" }, "\x80 10", { "subject" => "Café — fermé", "text" => "€ 10" } ],
      [ "UTF-8 that says nothing of itself", { Subject: "Café" }, "✓", { "subject" => "Café", "text" => "✓" } ],
      [ "a charset that nobody knows", { "Content-Type": "text/plain; charset=x-odd" }, "plain", { "text" => "plain" } ],
      [ "UTF-8 that says ASCII", { "Content-Type": "text/plain; charset=us-ascii" }, "✓", { "text" => "✓" } ],
      [ "another charset", { "Content-Type": "text/plain; charset=iso-8859-2" }, "\xB1", { "text" => "ą" } ],
      [ "a charset that is not true", { "Content-Type": "text/plain; charset=utf-8" }, "caf\xE9", { "text" => "café" } ],
      [ "an encoding that nobody knows", { "Content-Transfer-Encoding": "x-odd" }, "plain", { "text" => "plain" } ],
      [ "quoted-printable with bytes that are not", { Subject: "=?utf-8?Q?H=C\xE2\x823=A9?=" }, "x", { "subject" => "H=Câ‚3=A9", "text" => "x" } ],
      [ "an encoded word next to bytes that are not", { Subject: "=?utf-8?Q?Caf=C3=A9?= \xE9" }, "x", { "subject" => "=?utf-8?Q?Caf=C3=A9?= é", "text" => "x" } ],
      [ "a name that no header has", { "Bad name": "x" }, "x", { "text" => "x" } ],
      [ "two senders and two subjects", { From: "Ada <ada@example.com>\r\nFrom: Bob <bob@example.com>", Subject: "One\r\nSubject: Two" }, "x",
        { "from" => "bob@example.com", "from_name" => "Bob", "subject" => "Two", "text" => "x" } ],
      [ "a null character, and the text of one", { Subject: "a\0b" }, "c\0d \\u0000", { "subject" => "ab", "text" => "cd \\u0000" } ],
      [ "an address that is none", { From: "nobody at all" }, "x", { "from" => "nobody at all", "from_name" => nil, "text" => "x" } ],
      [ "no sender, no subject and no text", { From: nil, Subject: nil }, "", { "from" => nil, "from_name" => nil, "subject" => "", "text" => "" } ],
      [ "a date that is none", { Date: "yesterday" }, "x", { "text" => "x" } ],
      [ "a date that no clock shows", { Date: "Thu, 99 Foo 999999999 99:99:99 +9999" }, "x", { "text" => "x" } ],
      [ "parts without a boundary", { "Content-Type": "multipart/mixed" }, "x", { "text" => "x" } ],
      [ "parts that nothing ends", { "Content-Type": "multipart/mixed; boundary=b" }, "--b\r\n\r\nx", { "text" => "x" } ],
      [ "two texts", { "Content-Type": "multipart/mixed; boundary=b" }, two, { "text" => "one\n\ntwo" } ],
      [ "parts in parts", { "Content-Type": "multipart/mixed; boundary=b0" }, deep, { "text" => "deep" } ],
      [ "HTML alone", { "Content-Type": "text/html" }, "<style>p{}</style><p>One</p><script>x()</script><p>Two &amp; &lt;b&gt;</p>",
        { "text" => "One\n\nTwo & <b>", "html" => "<style>p{}</style><p>One</p><script>x()</script><p>Two &amp; &lt;b&gt;</p>" } ],
      [ "HTML over many lines", { "Content-Type": "text/html" }, "<p>It\n  did&nbsp;<b>not</b>\n  end.</p><pre>a\n  b</pre>",
        { "text" => "It did not end.\n\na\n  b", "html" => "<p>It\n  did&nbsp;<b>not</b>\n  end.</p><pre>a\n  b</pre>" } ],
      [ "a file alone", { "Content-Type": "application/pdf; name=a.pdf", "Content-Transfer-Encoding": "base64" }, "JVBERg==",
        { "text" => "", "attachments" => [ { "name" => "a.pdf", "type" => "application/pdf", "size" => 4 } ] } ],
      [ "a text as a file", { "Content-Disposition": "attachment; filename=a.txt" }, "x", { "text" => "", "attachments" => [ { "name" => "a.txt", "type" => "text/plain", "size" => 1 } ] } ]
    ].each_with_index do |(label, headers, body, expected), index|
      event = receive(@source, body, "Message-ID": "<#{index}@example.com>", **headers)

      assert_instance_of Event, event, label
      assert_equal({ **EMPTY, "from" => "ada@example.com", "from_name" => "Ada", "to" => "hidden@in.example.com", "subject" => "Hello", **expected }, event.payload, label)
    end
  end

  test "a mail that postie does not read is refused, and kept with the reason" do
    many = "--b\r\n\r\n\r\n" * 501
    deep = (1..30).map { "--b#{it - 1}\r\nContent-Type: multipart/mixed; boundary=b#{it}\r\n\r\n" }.join
    report = "--b\r\n\r\nIt did not arrive."

    [
      [ { "Content-Type": "multipart/mixed; boundary=b" }, many, /more than 500 parts/, false ],
      [ { "Content-Type": "multipart/mixed; boundary=b0" }, deep, /more than 20 inside each other/, false ],
      [ {}, "a" * 10.megabytes, /\AThe mail is \d+ Bytes over the limit of 10 MiB/, false ],
      [ {}, "\u0001" * 2.megabytes, /\AThe text of the mail is over the limit of 10 MiB/, false ],
      [ { Date: "1 " * 200 }, "x", /\Apostie cannot read this mail\.\z/, false ],
      [ { "X-Loop": "lists.example.com\r\nX-Loop: #{ApplicationMailer.host}" }, "x", /postie sent this mail itself/, false ],
      [ { "Auto-Submitted": "auto-replied (vacation)" }, "I am away.", /automatic answer/, true ],
      [ { "Content-Type": 'multipart/report; report-type="delivery-status"; boundary=b' }, report, /automatic answer/, true ],
      [ { "Content-Type": "multipart/report; boundary=b; report-type=disposition-notification" }, report, /automatic answer/, true ]
    ].each do |headers, body, reason, read|
      refusal = assert_no_difference(-> { Event.count }) { receive(@source, body, **headers) }
      refused = @source.refused_requests.newest_first.first

      assert_equal [ nil, refusal.reason ], [ refused.status, refused.reason ]
      assert_match reason, refused.reason
      assert_equal [ "MAIL", "Ada <ada@example.com>", read, false ], [ refused.request_method, refused.headers["from"], refused.body.present?, refused.passes ], reason.inspect
    end
    assert_equal 0, @source.let_in_refused_requests
  end

  test "an alert that a machine wrote is no automatic answer" do
    assert_instance_of Event, receive(@source, "Auto-Submitted": "auto-generated", Precedence: "bulk")
  end

  test "postie knows each mail that it sends itself" do
    mail = PasswordsMailer.reset(users(:one)).message
    raw = "X-Original-To: #{@source.mail_address}\r\n#{mail}"

    assert_match(/postie sent this mail itself/, InboundMail.receive(raw).sole.reason)
    assert_no_match(/password/i, @source.refused_requests.sole.attributes.slice("body", "query_string").to_s)
  end

  test "the same mail twice goes on once" do
    first, again, other = receive(@source), receive(@source), receive(@source, "Message-ID": "<2@mdm.example.com>")

    assert_equal [ false, true, false ], [ first, again, other ].map(&:held_back?)
    assert_equal first.id, again.repeat_of_id
  end

  test "mails with ids that break the rules, or without one, are no repeats" do
    events = [ "a b 1", "a b 2", nil, nil ].map { receive(@source, "Message-ID": it) }

    assert_equal [ "a b 1", "a b 2", nil, nil ], events.map(&:sender_id)
    assert_empty events.select(&:held_back?)
  end

  test "a mail goes to each source that the mail server says, or else to each one that it names" do
    webhooks = Source.create!(name: "Deploys", kind: "github")
    other = mail_source(name: "Backups")
    from = { From: other.mail_address }
    to_both = { To: "#{@source.mail_address}, Backups <#{other.mail_address}>" }

    assert_equal [ @source, other ], InboundMail.receive(mail_to(@source, **to_both)).map(&:source)
    assert_equal [ other ], InboundMail.receive(mail_to(@source, **to_both, "X-Original-To": other.mail_address)).map(&:source)
    assert_equal [ other ], InboundMail.receive(mail_to(@source, To: "team@example.com", "Delivered-To": other.mail_address)).map(&:source)
    assert_equal [ @source ], InboundMail.receive(mail_to(@source, To: "team@example.com", Cc: "\r\n\t<#{@source.mail_address.upcase}>", **from)).map(&:source)
    assert_equal [ @source ], InboundMail.receive(mail_to(@source, To: "#{@source.mail_address}, #{@source.mail_address}")).map(&:source)
    assert_empty InboundMail.receive(mail_to(@source, To: "team@example.com", "X-Original-To": "#{webhooks.token}@in.example.com"))
  end

  test "no event, and no refused mail, says what the address is" do
    encoded = [ @source.mail_address ].pack("m0")
    headers = { "X-Original-To": @source.mail_address, "X-Hidden": "=?utf-8?B?#{encoded}?=", Subject: "To #{@source.token.upcase}" }
    event = receive(@source, [ "Sent to #{@source.mail_address}" ].pack("m"), "Content-Transfer-Encoding": "base64", **headers)
    receive(@source, "Sent to #{@source.mail_address}", "Auto-Submitted": "auto-replied", **headers)
    html = receive(@source, "<b>#{@source.token.first(5)}</b>#{@source.token.from(5)}@in.example.com", "Content-Type": "text/html", "X-Null": @source.token.dup.insert(9, "\0"))

    assert_equal [ "To hidden", "Sent to hidden@in.example.com", "hidden@in.example.com" ], [ event.payload["subject"], event.payload["text"], event.headers["x-hidden"] ]
    assert_equal [ "hidden@in.example.com", "hidden" ], [ html.payload["text"], html.headers["x-null"] ]
    kept = [ event, @source.refused_requests.sole ].map { it.attributes.to_s }.join
    assert_no_match(/#{@source.token}|#{Regexp.escape(encoded)}/i, kept)
  end

  test "a replaced address takes mail until its time, and the event says that it came by it" do
    old = @source.mail_address
    @source.replace_token(keep: 1.hour)
    old_address = @source.retired_credentials.sole

    assert_equal [ old_address.id ], InboundMail.receive(mail_to(@source, To: old)).map(&:old_url_id)
    assert_equal [ nil ], InboundMail.receive(mail_to(@source)).map(&:old_url_id)
    travel(61.minutes) { assert_empty InboundMail.receive(mail_to(@source, To: old)) }
  end

  test "a header comes once for each time that it came" do
    assert_equal "a, b", receive(@source, "X-Tag": "a\r\nx-tag: b").headers["x-tag"]
  end

  test "a sample is an event like one of a real mail, and no mail server brought it" do
    event = @source.receive_sample(Source::Kind::MAIL)

    assert_nil event.request_method
    assert_match(/\ANon-compliance: iPad-\d+ · from alerts@mdm.example.com\z/, event.name)
    assert_match(/is out of compliance: no passcode is set\.\nPolicy: Staff devices\z/, event.payload["text"])
    assert_equal [ "text/csv" ], event.payload["attachments"].pluck("type")
    assert_nil @source.last_mail_at

    assert_equal receive(@source).created_at, @source.last_mail_at
  end
end
