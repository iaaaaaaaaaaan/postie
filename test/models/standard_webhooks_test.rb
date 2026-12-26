require "test_helper"

# The secret, the message, its signature and the headers are those with which the reference libraries test themselves, see
# https://github.com/standard-webhooks/standard-webhooks/blob/main/libraries/go/webhook_test.go.
class StandardWebhooksTest < ActiveSupport::TestCase
  SECRET = "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw"
  ID, SENT_AT, BODY = "msg_p5jXN8AQM9LWM0D4loKWxJek", Time.at(1614265330), '{"test": 2432232314}'
  SIGNATURE = "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE="
  ANOTHER = "v1,Ceo5qEr07ixe2NLpvHk3FH9bwy/WavXrAFQ/9tdO6mc="
  # Of the specification, made with a private key.
  PUBLIC_KEY_ONE = "v2a,kG9XaxZjAEpKB8KeQQb5G1Xp73YH5Rf5gxoWe7cg1kYMiyspdtZXe9w+dAwKeOurAwxfqmlOG/QR4m9s37DzAg=="

  test "postie signs a message as the libraries do, whether the secret has its prefix or not" do
    [ SECRET, SECRET.delete_prefix("whsec_") ].each do |secret|
      assert_equal({ "webhook-id" => ID, "webhook-timestamp" => "1614265330", "webhook-signature" => SIGNATURE }, StandardWebhooks.headers(id: ID, body: BODY, secret:, at: SENT_AT))
      assert StandardWebhooks.signed?(webhook, secret)
    end
  end

  test "one signature that matches is enough, whatever else is in the header" do
    [ "#{ANOTHER} #{ANOTHER.sub("v1", "v2")} #{SIGNATURE} #{ANOTHER}", "#{SIGNATURE} #{PUBLIC_KEY_ONE}", "v1 #{SIGNATURE}", ",,, v1,not,base64  #{SIGNATURE}" ].each do |signatures|
      assert StandardWebhooks.signed?(webhook("webhook-signature" => signatures), SECRET), signatures
    end
  end

  test "a signature counts only whole, as version v1, and for this id, timestamp, body and secret" do
    [ ANOTHER, "v1,", SIGNATURE.sub("v1", "v2"), "#{SIGNATURE},extra", SIGNATURE.chop, PUBLIC_KEY_ONE ].each do |signatures|
      assert_not StandardWebhooks.signed?(webhook("webhook-signature" => signatures), SECRET), signatures
    end
    [ webhook("webhook-id" => "msg_2"), webhook("webhook-timestamp" => "1614265331"), webhook(body: BODY.delete(" ")) ].each { assert_not StandardWebhooks.signed?(it, SECRET) }
    assert_not StandardWebhooks.signed?(webhook, StandardWebhooks.new_secret)
  end

  test "what is wrong with the headers has its own words" do
    {
      { "webhook-id" => nil } => "The webhook-id header is missing.",
      { "webhook-timestamp" => "" } => "The webhook-timestamp header is missing.",
      { "webhook-signature" => nil } => "The webhook-signature header is missing.",
      { "webhook-timestamp" => "2021-02-25T15:02:10Z" } => "The webhook-timestamp header is not a time in seconds.",
      { "webhook-signature" => PUBLIC_KEY_ONE } => "The webhook-signature header has no signature of version v1."
    }.each { |headers, words| assert_equal words, StandardWebhooks.flaw_in(webhook(headers)) }
  end

  test "a webhook can come 5 minutes after its timestamp, or before it, and no more" do
    [ -5.minutes, 0, 5.minutes ].each { |off| assert_nil StandardWebhooks.flaw_in(webhook(received_at: SENT_AT + off)) }

    assert_equal "The webhook-timestamp is more than 5 minutes before the webhook came.", StandardWebhooks.flaw_in(webhook(received_at: SENT_AT + 301))
    assert_equal "The webhook-timestamp is more than 5 minutes after the webhook came.", StandardWebhooks.flaw_in(webhook(received_at: SENT_AT - 301))
  end

  test "a secret is base64, as senders show it: with a prefix or two, or without the = at its end" do
    [ SECRET, SECRET.delete_prefix("whsec_"), "v1,#{SECRET}", "whsec_#{[ "a" * 25 ].pack("m0").delete("=")}", StandardWebhooks.new_secret ].each { assert_nil StandardWebhooks.flaw_in_secret(it), it }
    assert StandardWebhooks.signed?(webhook, "v1,#{SECRET}")
    assert_equal StandardWebhooks.headers(id: ID, body: BODY, secret: "whsec_YWI="), StandardWebhooks.headers(id: ID, body: BODY, secret: "whsec_YWI")
    assert_equal 24, StandardWebhooks.new_secret.delete_prefix("whsec_").unpack1("m0").bytesize

    [ "whsec_", "a secret", "whsec_#{SECRET.last(5)}", "é" ].each { assert_equal "That is not a Standard Webhooks secret. It is base64 text, usually after whsec_.", StandardWebhooks.flaw_in_secret(it), it }
    assert_match(/\AThat is a public key, /, StandardWebhooks.flaw_in_secret("whpk_uWKK13PfwqyOgrqT0OrWKcS2uVD7e89+oUKnkoPjx7w="))
  end

  private
    def webhook(changed = {}, body: BODY, received_at: SENT_AT, **more)
      Webhook.new(headers: { "webhook-id" => ID, "webhook-timestamp" => "1614265330", "webhook-signature" => SIGNATURE, **changed, **more }.compact, body:, received_at:)
    end
end
