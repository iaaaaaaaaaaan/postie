require "test_helper"
require "test_helpers/mail_test_helper"

class InboundMailIntegrationTest < ActionDispatch::IntegrationTest
  include MailTestHelper

  SECRETS = { "RAILS_INBOUND_EMAIL_PASSWORD" => "an ingress password", "MAILGUN_INGRESS_SIGNING_KEY" => "a signing key", "MANDRILL_INGRESS_API_KEY" => "an API key" }
  BASIC = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("actionmailbox", "an ingress password") }

  setup do
    @before = ENV.slice(*SECRETS.keys)
    ENV.update(SECRETS)
    @source = mail_source
    @mail = mail_to(@source, "Très bien", To: "team@example.com")
  end

  teardown do
    SECRETS.each_key { ENV[it] = @before[it] }
    ActionMailbox.ingress = :relay
  end

  test "a mail server of the operator hands a mail over" do
    assert_difference -> { @source.events.count }, 1 do
      relay "X-Original-To: #{@source.mail_address}\r\n#{@mail}"
    end

    assert_response :ok
    assert_equal "Très bien", @source.events.sole.payload["text"]
  end

  test "the mail services that Rails knows hand a mail over" do
    named = mail_to(@source, "Très bien")

    via(:mailgun) { mailgun @mail }
    via(:mandrill) { mandrill named }
    via(:postmark) { postmark @mail }
    via(:sendgrid) { sendgrid @mail }
  end

  test "a mail of a service becomes an event up to the limit, and over it the source says so" do
    file = "\r\n--b\r\nContent-Type: application/zip; name=a.zip\r\nContent-Transfer-Encoding: base64\r\n\r\n"
    mail = ->(size) { mail_to(@source, "--b\r\n\r\nTrès bien#{file}#{"UEsDB+/=\r\n" * (size / 10)}--b--", "Message-ID": "<#{size}@example.com>", "Content-Type": "multipart/mixed; boundary=b") }

    { mailgun: 25, mandrill: 25, postmark: 35, sendgrid: 30 }.each do |ingress, largest|
      via(ingress) { send ingress, mail[9.megabytes] }

      assert_difference(-> { @source.refused_requests.where("reason LIKE '%over the limit of 10 MiB.'").count }, 1, ingress) { send ingress, mail[largest * 1_000_000] }
      assert_response :ok
    end
  end

  test "the limit of the body of a request never refuses a mail, whether the request says how long it is or not" do
    mail = mail_to(@source, "x" * 600.kilobytes)
    time = Time.current.to_i
    signed = form(timestamp: time, token: "a-token", signature: OpenSSL::HMAC.hexdigest("SHA256", "a signing key", "#{time}a-token"), "body-mime": mail)
    assert_operator mail.bytesize, :>, BodyLimit::MAX_SIZE

    [ [ :relay, mail, "message/rfc822" ], [ :mailgun, signed, "application/x-www-form-urlencoded" ] ].product([ true, false ]).each do |(ingress, body, type), length|
      ActionMailbox.ingress = ingress
      path = ingress == :relay ? rails_relay_inbound_emails_path : rails_mailgun_inbound_emails_path
      env = Rack::MockRequest.env_for(path, method: "POST", input: body, "CONTENT_TYPE" => type, "HTTP_AUTHORIZATION" => BASIC["Authorization"])
      env.delete("CONTENT_LENGTH") unless length

      assert_equal 200, Rails.application.call(env).first, [ ingress, length ]
    end
    assert_equal 4, @source.events.count
  end

  test "a service can send what it read of a mail in another charset" do
    via(:mailgun) { mailgun @mail, subject: "Caf\xE9", "X-List[a": "x", "X-List": "x" }
    via(:sendgrid) { sendgrid @mail, subject: "Caf\xE9" }
  end

  test "nobody hands a mail over without the password, or by another way than the one that is set" do
    assert_no_difference -> { Event.count } do
      relay mail_to(@source), headers: {}
      assert_response :unauthorized

      post rails_postmark_inbound_emails_path, params: { RawEmail: mail_to(@source) }, headers: BASIC
      assert_response :not_found
    end
  end

  test "postie reads nothing of a request without the password, and nothing for a mail service that it does not use" do
    wrong = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("actionmailbox", "a guess") }

    [ [ :relay, "message/rfc822" ], [ :relay, "application/json" ], [ :postmark, "application/json" ], [ :sendgrid, "multipart/form-data; boundary=part" ], [ :sendgrid, nil ] ].each do |ingress, type|
      ActionMailbox.ingress = ingress
      assert_equal [ 0, 401 ], bytes_read(ingress, type), [ ingress, type ]
      assert_equal [ 0, 401 ], bytes_read(ingress, type, **wrong), [ ingress, type ]

      ActionMailbox.ingress = :mailgun
      assert_equal [ 0, 404 ], bytes_read(ingress, type, **BASIC), [ ingress, type ]
    end
  end

  test "a mail waits for its turn without being read, and gets 503 when the wait ends, so that its sender sends it again" do
    turn = MailIngress::TURN.pop
    MailIngress.longest_wait, before = 0.1, MailIngress.longest_wait
    stranger = form(timestamp: Time.current.to_i, token: "a-token", signature: "a guess", "body-mime": @mail)

    mail = "X-Original-To: #{@source.mail_address}\r\n#{@mail}"
    input = Pieces.new(mail)
    post rails_relay_inbound_emails_path, headers: { "Content-Type" => "message/rfc822", **BASIC }, env: { "rack.input" => input, "CONTENT_LENGTH" => mail.bytesize.to_s }
    assert_response :service_unavailable
    assert_equal [ "60", 0 ], [ response.headers["retry-after"], input.pos ]

    ActionMailbox.ingress = :mailgun
    post rails_mailgun_inbound_emails_path, params: stranger, headers: { "Content-Type" => "application/x-www-form-urlencoded" }
    assert_response :unauthorized # at once, since a stranger waits for nothing
    assert_empty @source.events

    MailIngress::TURN << turn
    via(:relay) { relay mail }
  ensure
    MailIngress::TURN << turn if MailIngress::TURN.empty?
    MailIngress.longest_wait = before
  end

  test "a mail leaves no copy of itself behind, so that the next one finds the memory free" do
    line = "#{SecureRandom.hex(16)}\r\n" # of this mail only
    file = Tempfile.new("mail", binmode: true) # as Puma keeps a long request
    file.write "X-Original-To: #{@source.mail_address}\r\n#{mail_to(@source, line * (3.megabytes / line.size))}"
    file.rewind
    env = Rack::MockRequest.env_for(rails_relay_inbound_emails_path, method: "POST", input: file, "CONTENT_TYPE" => "message/rfc822", "HTTP_AUTHORIZATION" => BASIC["Authorization"])

    assert_equal 200, Rails.application.call(env).first
    assert_equal 1, @source.events.count
    assert_empty ObjectSpace.each_object(String).select { it.bytesize >= 3.megabytes && it.include?(line) }.map(&:bytesize)
  ensure
    file&.close!
  end

  test "postie keeps no mail of a form that the key of the service did not sign, and reads a piece of it at a time" do
    fields = { timestamp: Time.current.to_i, token: "a-token", signature: "a guess", "body-mime": mail_to(@source, "x" * 300.kilobytes) }
    parts = fields.map { |name, value| "--b\r\nContent-Disposition: form-data; name=\"#{name}\"\r\n\r\n#{value}\r\n" }.join + "--b--\r\n"

    [ [ :mailgun, form(fields), nil ], [ :mailgun, parts, "multipart/form-data; boundary=b" ], [ :mandrill, form(mandrill_events: fields[:"body-mime"]), nil ] ].each do |ingress, body, type|
      ActionMailbox.ingress = ingress
      input = Pieces.new(body)
      post "/rails/action_mailbox/#{ingress}/inbound_emails#{"/mime" if ingress == :mailgun}", headers: { "Content-Type" => type || "application/x-www-form-urlencoded", "X-Mandrill-Signature" => "a guess" },
        env: { "rack.input" => input, "CONTENT_LENGTH" => body.bytesize.to_s }

      assert_response :unauthorized
      assert_equal [ body.bytesize, MailIngress::Form::PIECE ], [ input.pos, input.longest ], ingress
      assert_empty request.POST.keys & MailIngress::MAILS, ingress
    end
    assert_empty @source.events
  end

  test "postie refuses a form of Mandrill without a signature, and answers its check of the URL" do
    ActionMailbox.ingress = :mandrill

    post rails_mandrill_inbound_emails_path, params: form(mandrill_events: "[]")
    assert_response :unauthorized
    head rails_mandrill_inbound_health_check_path
    assert_response :ok
  end

  test "a long number does not keep postie busy before it knows who sent it" do
    ActionMailbox.ingress = :mailgun

    mailgun @mail, timestamp: "7" * 4096
    assert_response :unauthorized
    mailgun @mail, timestamp: "7" * 4097
    assert_response :bad_request
  end

  test "postie finds the mail in the JSON of a service, whatever else that has" do
    tricky = mail_to(@source, %(Très bien), Subject: %q(a "RawEmail": "b" \ \" c), "X-Original-To": nil)
    extra = { Headers: [ { Name: "RawEmail", Value: ": \"x\"" }, { Name: "\"RawEmail\":\"x\"", Value: "1" } ], Attachments: [ { Name: "a.txt", Content: "eA==" } ] }

    via(:postmark) { postmark tricky, **extra }
    assert_equal %q(a "RawEmail": "b" \ \" c), @source.events.sole.payload["subject"]

    post rails_postmark_inbound_emails_path, params: { Headers: [] }.to_json, headers: { **BASIC, "Content-Type" => "application/json" }
    assert_response :unprocessable_content
  end

  test "postie says what is wrong with the JSON of a service" do
    ActionMailbox.ingress = :postmark

    { "{" => "not JSON", "" => nil, "[]" => "not an object", "#{"[" * 200}" => "not JSON", "[#{"{}," * 1_000_000}{}]" => "more than 1000000 objects" }.each do |json, reason|
      post rails_postmark_inbound_emails_path, params: json, headers: { **BASIC, "Content-Type" => "application/json" }

      assert_equal reason ? 400 : 422, response.status
      assert_match reason, response.body if reason
    end

    # Rails reads a value that is not text as the text of a mail.
    { nil => 422, true => 200, 25 => 200 }.each do |value, status|
      post rails_postmark_inbound_emails_path, params: { RawEmail: value, OriginalRecipient: @source.mail_address }.to_json, headers: { **BASIC, "Content-Type" => "application/json" }
      assert_equal status, response.status, value.inspect
    end
  end

  test "a mail server sends a mail again when postie could not store it" do
    Event.define_singleton_method(:lease_connection) { raise ActiveRecord::ConnectionNotEstablished }
    assert_raises(ActiveRecord::ConnectionNotEstablished) { relay mail_to(@source) }
    Event.singleton_class.remove_method(:lease_connection)
    assert_empty @source.events

    relay mail_to(@source)
    assert_response :ok
    assert_not @source.events.sole.held_back?
  end

  test "the token of one way in does not open the other" do
    post hook_path(@source.token), params: +"{}"
    assert_response :not_found

    webhooks = Source.create!(name: "Deploys", kind: "github")
    relay mail_to(@source, To: "#{webhooks.token}@in.example.com")
    assert_response :ok
    assert_empty Event.where(source: [ @source, webhooks ])
  end

  test "a request that Rails cannot read leaves nothing of it in the log" do
    details = Rails.application.env_config["action_dispatch.show_detailed_exceptions"]
    Rails.application.env_config["action_dispatch.show_detailed_exceptions"] = false # as in production

    _, error = capture_subprocess_io_and_log do
      # What curl says of a body when nobody tells it otherwise.
      relay "a private note 100% #{@source.mail_address}", headers: { **BASIC, "Content-Type" => "application/x-www-form-urlencoded" }
      assert_response :unsupported_media_type
      relay "a private note to #{@source.mail_address}", headers: { **BASIC, "Content-Type" => "multipart/form-data; boundary=b" }

      ActionMailbox.ingress = :postmark
      post rails_postmark_inbound_emails_path, params: %({"a private note": #{@source.mail_address}, "RawEmail": "\\q#{@source.mail_address}"), headers: { **BASIC, "Content-Type" => "application/json" }
      assert_response :bad_request

      ActionMailbox.ingress = :sendgrid
      sendgrid @mail, envelope: "a private address \xFF #{@source.mail_address}"
      assert_response :bad_request
    end

    assert_no_match(/private|#{@source.token}/i, "#{@log}#{error}")
    assert_empty @source.events
  ensure
    Rails.application.env_config["action_dispatch.show_detailed_exceptions"] = details
  end

  test "neither the log nor the standard error has the address, or what a mail says" do
    _, error = capture_subprocess_io_and_log do
      relay mail_to(@source, "a private note", "X-Original-To": @source.mail_address, "Content-Type": "a private header #{@source.mail_address}", Date: "a private date #{@source.token}")
      assert_response :ok
      post "http://www.example.com//rails//action_mailbox/relay/inbound_emails", params: "a private note #{@source.token}", headers: { **BASIC, "Content-Type" => "message/rfc822" }
      relay mail_to(@source, "x", "A private name": "a private value #{@source.token}")
      assert_response :ok
      ActionMailbox.ingress = :mailgun
      post rails_mailgun_inbound_emails_path, params: { recipient: @source.mail_address, "body-mime": "Subject: a private subject", timestamp: "1", token: "a-token", signature: "a-signature" }
      assert_response :unauthorized
      get new_session_path
    end

    assert_match new_session_path, @log
    assert_no_match(/private|#{@source.token}/i, "#{@log}#{error}")
  end

  private
    # An input that knows the most that postie read of it at once.
    class Pieces < StringIO
      attr_reader :longest

      def read(length = nil, *)
        @longest = [ @longest.to_i, length || size - pos ].max
        super
      end
    end

    def relay(raw, headers: BASIC)
      post rails_relay_inbound_emails_path, params: raw, headers: { "Content-Type" => "message/rfc822", **headers }
    end

    def mailgun(mail, **fields)
      time, token = Time.current.to_i, "a-token"
      signature = OpenSSL::HMAC.hexdigest("SHA256", "a signing key", "#{time}#{token}")
      post rails_mailgun_inbound_emails_path, params: form(timestamp: time, token:, signature:, recipient: @source.mail_address, "body-mime": mail, **fields)
    end

    def mandrill(mail)
      events = [ { event: "inbound", msg: { raw_msg: mail.dup.force_encoding("UTF-8") } } ].to_json
      signature = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA1", "an API key", "#{rails_mandrill_inbound_emails_url}mandrill_events#{events}"))
      post rails_mandrill_inbound_emails_path, params: form(mandrill_events: events), headers: { "X-Mandrill-Signature" => signature }
    end

    def postmark(mail, **fields)
      body = { **fields, OriginalRecipient: @source.mail_address, RawEmail: mail.dup.force_encoding("UTF-8") }.to_json
      post rails_postmark_inbound_emails_path, params: body, headers: { **BASIC, "Content-Type" => "application/json" }
    end

    # How much of a request postie reads, and what it answers.
    def bytes_read(ingress, type, **headers)
      body = StringIO.new("a=b&" * 1000)
      post "/rails/action_mailbox/#{ingress}/inbound_emails", headers: { **headers, "Content-Type" => type }, env: { "rack.input" => body, "CONTENT_LENGTH" => body.size.to_s }

      [ body.pos, response.status ]
    end

    # Rails needs seconds to make this of a large mail.
    def form(fields)
      fields.map { |name, value| "#{name}=#{CGI.escape(value.to_s)}" }.join("&")
    end

    # It sends a form with parts, and each field in the charset that it came in.
    def sendgrid(mail, **fields)
      body = { email: mail, envelope: { to: [ @source.mail_address ], from: "a@example.com" }.to_json, **fields }.map { |name, value| "--part\r\nContent-Disposition: form-data; name=\"#{name}\"\r\n\r\n".b + value.b + "\r\n".b }.join + "--part--\r\n"
      post rails_sendgrid_inbound_emails_path, params: body, headers: { **BASIC, "Content-Type" => "multipart/form-data; boundary=part" }
    end

    def via(ingress)
      ActionMailbox.ingress = ingress

      assert_difference(-> { @source.events.count }, 1, ingress) { yield }
      assert_equal 200, response.status, ingress
      assert_equal "Très bien", @source.events.order(:id).last.payload["text"], ingress
    end

    def capture_subprocess_io_and_log(&)
      capture_io { @log = capture_log(&) }
    end
end
