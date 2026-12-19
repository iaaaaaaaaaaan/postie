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

    assert_response :no_content
    assert_equal "Très bien", @source.events.sole.payload["text"]
  end

  test "the mail services that Rails knows hand a mail over" do
    address = @source.mail_address
    named = mail_to(@source, "Très bien")
    @via = 0

    via(:mailgun) do
      time, token = Time.current.to_i, "a-token"
      post rails_mailgun_inbound_emails_path, params: { timestamp: time, token:, signature: OpenSSL::HMAC.hexdigest("SHA256", "a signing key", "#{time}#{token}"), recipient: address, "body-mime": @mail }
    end
    via(:mandrill) do
      events = [ { event: "inbound", msg: { raw_msg: named.dup.force_encoding("UTF-8") } } ].to_json
      signature = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA1", "an API key", "#{rails_mandrill_inbound_emails_url}mandrill_events#{events}"))
      post rails_mandrill_inbound_emails_path, params: { mandrill_events: events }, headers: { "X-Mandrill-Signature" => signature }
    end
    via(:postmark) { post rails_postmark_inbound_emails_path, params: { RawEmail: @mail.dup.force_encoding("UTF-8"), OriginalRecipient: address }, headers: BASIC, as: :json }
    via(:sendgrid) { post rails_sendgrid_inbound_emails_path, params: { email: @mail, envelope: { to: [ address ], from: "a@example.com" }.to_json }, headers: BASIC }
  end

  test "nobody hands a mail over without the password, or by another way than the one that is set" do
    assert_no_difference -> { Event.count } do
      relay mail_to(@source), headers: {}
      assert_response :unauthorized

      post rails_postmark_inbound_emails_path, params: { RawEmail: mail_to(@source) }, headers: BASIC
      assert_response :not_found
    end
  end

  test "a mail server sends a mail again when postie could not store it" do
    Event.define_singleton_method(:lease_connection) { raise ActiveRecord::ConnectionNotEstablished }
    assert_raises(ActiveRecord::ConnectionNotEstablished) { relay mail_to(@source) }
    Event.singleton_class.remove_method(:lease_connection)
    assert_empty @source.events

    relay mail_to(@source)
    assert_response :no_content
    assert_not @source.events.sole.held_back?
  end

  test "the token of one way in does not open the other" do
    post hook_path(@source.token), params: +"{}"
    assert_response :not_found

    webhooks = Source.create!(name: "Deploys", kind: "github")
    relay mail_to(@source, To: "#{webhooks.token}@in.example.com")
    assert_response :no_content
    assert_empty Event.where(source: [ @source, webhooks ])
  end

  test "neither the log nor the standard error has the address, or what a mail says" do
    _, error = capture_subprocess_io_and_log do
      relay mail_to(@source, "a private note", "X-Original-To": @source.mail_address, "Content-Type": "a private header #{@source.mail_address}", Date: "a private date #{@source.token}")
      assert_response :no_content
      post "http://www.example.com//rails//action_mailbox/relay/inbound_emails", params: "a private note #{@source.token}", headers: { **BASIC, "Content-Type" => "message/rfc822" }
      relay mail_to(@source, "x", "A private name": "a private value #{@source.token}")
      assert_response :no_content
      ActionMailbox.ingress = :mailgun
      post rails_mailgun_inbound_emails_path, params: { recipient: @source.mail_address, "body-mime": "Subject: a private subject", timestamp: "1", token: "a-token", signature: "a-signature" }
      assert_response :unauthorized
      get new_session_path
    end

    assert_match new_session_path, @log
    assert_no_match(/private|#{@source.token}/i, "#{@log}#{error}")
  end

  private
    def relay(raw, headers: BASIC)
      post rails_relay_inbound_emails_path, params: raw, headers: { "Content-Type" => "message/rfc822", **headers }
    end

    def via(ingress)
      ActionMailbox.ingress = ingress

      yield
      assert_includes 200..204, response.status, ingress
      assert_equal "Très bien", @source.events.order(:id).last.payload["text"], ingress
      assert_equal @via += 1, @source.events.count, ingress
    end

    def capture_subprocess_io_and_log(&)
      capture_io { @log = capture_log(&) }
    end
end
