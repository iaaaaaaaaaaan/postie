require "test_helper"
require "test_helpers/fake_smtp"
require "test_helpers/queue_test_helper"

class Destination::MailTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include QueueTestHelper

  teardown do
    @smtp&.stop
    DestinationMailer.delivery_method = :test
    DestinationMailer.perform_deliveries = true
  end

  test "a mail goes to one address" do
    [ "team@example.com", "a.b+c@mail.example.com" ].each { |address| assert Destination::Mail.new(name: "ops", address:).valid?, address }
    [ nil, "", "team", "a@example.com, b@example.com", "a@example.com\r\nBcc: b@example.com", "Team <a@example.com>" ].each do |address|
      destination = Destination::Mail.new(name: "ops", address:)

      assert destination.invalid?, address.inspect
      assert_equal [ "To is invalid" ], destination.errors.full_messages
    end
  end

  test "the mail is plain text, and postie keeps what went out and what the server said" do
    outcome = send_through({ "text" => "Héllo <b>you</b>\n.\nBye", "subject" => "Deploy of é" })
    mail = @smtp.mails.pop(true)

    assert_equal [ [ "team@example.com" ], [ "postie@example.com" ], "Deploy of é", "postie-7@example.com", "auto-generated" ], [ mail.to, mail.from, mail.subject, mail.message_id, mail["Auto-Submitted"].to_s ]
    assert_equal [ "text/plain", false, "Héllo <b>you</b>\n.\nBye" ], [ mail.mime_type, mail.multipart?, mail.decoded.gsub("\r\n", "\n").chomp ]
    assert_instance_of Destination::Delivered, outcome
    assert_equal({
      request_line: "To: team@example.com",
      request_headers: { "from" => "postie@example.com", "subject" => "Deploy of é", "message-id" => "postie-7@example.com" },
      request_body: "Héllo <b>you</b>\n.\nBye", response_code: 250, response_body: "250 2.0.0 Queued as 4F2A\n", error: nil
    }, outcome.exchange.to_h)
  end

  test "a webhook cannot write a header of the mail" do
    send_through({ "text" => "a", "subject" => "Hi\r\nBcc: evil@example.com\r\n\r\nbody" })
    mail = @smtp.mails.pop(true)

    assert_equal [ "Hi Bcc: evil@example.com body", nil, [ "team@example.com" ] ], [ mail.subject, mail.bcc, mail.destinations ]
  end

  test "a follow-up answers the first mail and keeps its subject" do
    root = send_through({ "text" => "Opened", "subject" => "PR #45" }).root
    assert_equal({ message_id: "postie-7@example.com", subject: "PR #45" }, root)
    @smtp.mails.clear

    send_through({ "text" => "by mina", "subject" => "Merged" }, conversation: Conversation.new(root: root.as_json), id: "postie-8")
    mail = @smtp.mails.pop(true)

    assert_equal [ "Re: PR #45", "postie-7@example.com", "postie-7@example.com", "postie-8@example.com", "Merged\n\nby mina" ], [ mail.subject, mail.in_reply_to, mail.references, mail.message_id, mail.decoded.gsub("\r\n", "\n").chomp ]
  end

  {
    { "RCPT" => "550 5.1.1 No such user" } => [ Destination::Rejected, 550, "It refused this mail for good." ],
    { "." => "554 5.7.1 Spam" } => [ Destination::Rejected, 554, "It refused this mail for good." ],
    { "MAIL" => "530 5.7.0 Sign in first" } => [ Destination::Rejected, 530, "It refused postie's sign-in. Whoever runs this server checks the SMTP user and password." ],
    { "AUTH" => "535 5.7.8 Wrong password" } => [ Destination::Rejected, 535, "It refused postie's sign-in. Whoever runs this server checks the SMTP user and password." ],
    { "AUTH" => "454 4.7.0 Temporary authentication failure" } => [ Destination::Retry, 454, "It cannot take this mail right now." ],
    { "AUTH" => "421 4.7.0 Too many sign-ins" } => [ Destination::Retry, 421, "It cannot take this mail right now." ],
    { "RCPT" => "451 4.7.1 Come back later" } => [ Destination::Retry, 451, "It cannot take this mail right now." ],
    { "." => "452 4.3.1 Full" } => [ Destination::Retry, 452, "It cannot take this mail right now." ]
  }.each do |answers, (outcome_class, code, words)|
    test "the mail server answers #{answers.values.sole}" do
      outcome = send_through({ "text" => "a", "subject" => "b" }, answers:)

      assert_instance_of outcome_class, outcome
      assert_equal [ code, answers.values.sole, nil ], [ outcome.exchange.response_code, outcome.exchange.response_body.chomp, outcome.exchange.error ]
      assert_equal "The mail server answered #{code}. #{words}", destination.explain(code)
    end
  end

  test "a mail server that is not there is tried again" do
    lose_smtp
    outcome = deliver({ "text" => "a", "subject" => "b" })

    assert_instance_of Destination::Retry, outcome
    assert_match(/\AThe connection to the mail server failed\. /, outcome.exchange.error)
  end

  test "mails wait while the mail server is down, and go oldest first, each in its thread, when it is back" do
    freeze_time
    connection = connect_team(sending("Build ", path: "body.n").merge("thread" => "body.pr"))
    lose_smtp
    [ 45, 46, 45, 45 ].each.with_index(1) { |pr, n| sources(:github).events.create!(headers: {}, body: { pr:, n: }.to_json) }
    run_jobs_for 8.hours

    assert connection.destination.reload.down?
    assert_match(/\AThe connection to the mail server failed\. /, connection.destination.last_answer)
    assert_equal 4, Delivery.waiting.count

    start_smtp
    run_jobs_for 6.minutes

    ids = Delivery.order(:id).ids.map { "postie-#{it}@example.com" }
    mails = Array.new(@smtp.mails.size) { @smtp.mails.pop }
    assert_equal [ [ "Build 1", nil ], [ "Build 2", nil ], [ "Re: Build 1", ids.first ], [ "Re: Build 1", ids.first ] ], mails.map { [ it.subject, it.in_reply_to ] }
    assert_equal ids, mails.map(&:message_id)
    assert connection.destination.reload.up?
  end

  test "a mail server that asks to come back later is quoted as it answers, not in the words of HTTP" do
    freeze_time
    connection = connect_team(sending("Build"))
    start_smtp("MAIL" => "451 4.3.0 Try again later")
    3.times { sources(:github).events.create!(headers: {}, body: "{}") }
    run_due_jobs

    assert_equal [ "down", "451 4.3.0 Try again later" ], connection.destination.reload.values_at(:health, :last_answer)
  end

  test "a burst of mails is one mail that lists them" do
    freeze_time
    connect_team(sending("Build ", path: "body.n")).update!(bundle_over: 3)
    start_smtp
    (1..8).each { |n| sources(:github).events.create!(headers: {}, body: { n: }.to_json) }
    run_jobs_for 2.minutes

    mails = Array.new(@smtp.mails.size) { @smtp.mails.pop }
    assert_equal [ "Build 1", "Build 2", "Build 3", "5 events from github in 1 min" ], mails.map(&:subject)
    assert_equal Delivery.order(:id).ids.first(3).map { "postie-#{it}@example.com" }, mails.map(&:message_id) & Delivery.ids.map { "postie-#{it}@example.com" }, "the ID of a burst is no delivery's"
    assert_equal (4..8).map { "• Build #{it}" }, mails.last.decoded.split(/\r?\n/)
  end

  test "a burst that mail is off for fails as one" do
    freeze_time
    connect_team(sending("Build ", path: "body.n")).update!(bundle_over: 3)
    start_smtp
    (1..8).each { |n| sources(:github).events.create!(headers: {}, body: { n: }.to_json) }
    run_due_jobs

    travel 1.minute
    without_mail { Delivery.due.order(:id).first.deliver }

    assert_equal [ [ "delivered", nil ] ] * 3 + [ [ "failed", Destination::Mail::OFF ] ] * 5, Delivery.order(:id).pluck(:status, :last_error)
  end

  test "postie says so when mail is off, and sends nothing" do
    assert_nil Destination::Mail.obstacle
    ActionMailer::Base.perform_deliveries = false

    assert_equal "postie cannot send mail yet. Whoever runs this server turns it on with SMTP_ADDRESS.", Destination::Mail.obstacle
    error = assert_raises(Destination::Unsendable) { deliver({ "text" => "a", "subject" => "b" }) }
    assert_equal Destination::Mail.obstacle, error.message
  ensure
    ActionMailer::Base.perform_deliveries = true
  end

  test "a mail without text is not sent" do
    assert_raises(Destination::Unsendable) { deliver({ "text" => " ", "subject" => "b" }) }
  end

  private
    def destination = Destination::Mail.new(name: "ops", address: "team@example.com")

    def connect_team(transform)
      Connection.create!(source: sources(:github), destination: destination.tap(&:save!), transform:)
    end

    def deliver(payload, conversation: nil, id: "postie-7")
      destination.deliver(Destination::Message.new(id:, payload:, event: events(:push), conversation:))
    end

    def send_through(payload, answers: {}, **options)
      start_smtp(answers)

      deliver(payload, **options)
    end

    def start_smtp(answers = {})
      @smtp&.stop
      @smtp = FakeSmtp.new(answers)
      send_mail_to @smtp.port
    end

    # Nobody answers at port 9. The port of a server that stopped can go to the server of a test in another process.
    def lose_smtp = send_mail_to(9)

    def send_mail_to(port)
      DestinationMailer.delivery_method = :smtp
      DestinationMailer.smtp_settings = { address: "127.0.0.1", port:, user_name: "postie", password: "secret", authentication: "plain" }
    end
end
