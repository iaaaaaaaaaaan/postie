require "test_helper"

class Source::GithubSignatureTest < ActiveSupport::TestCase
  # https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries#testing-the-webhook-payload-validation
  SECRET, BODY = "It's a Secret to Everybody", "Hello, World!"
  VALUE = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"

  test "GitHub signs the body with the secret" do
    assert_equal VALUE, sign(Webhook.new(body: BODY)).headers["x-hub-signature-256"]

    assert signed?(VALUE)
    assert_not signed?(VALUE, body: "#{BODY} ")
    assert_not signed?(VALUE, secret: "#{SECRET}x")
    [ VALUE.chop, "x", VALUE.delete_prefix("sha256="), VALUE.sub(/\h+\z/, &:upcase) ].each { |value| assert_not signed?(value), value }
  end

  test "a signature covers the bytes of a body that is not ASCII" do
    webhook = sign(Webhook.new(body: "a=é"), "é")

    assert Source::GithubSignature.signed?(webhook, "é")
    assert_not signed?(webhook.headers["x-hub-signature-256"], body: "a=e", secret: "é")
  end

  private
    def sign(webhook, secret = SECRET) = Source::GithubSignature.sign(webhook, secret)

    def signed?(value, body: BODY, secret: SECRET)
      Source::GithubSignature.signed?(Webhook.new(headers: { "x-hub-signature-256" => value }, body:), secret)
    end
end
