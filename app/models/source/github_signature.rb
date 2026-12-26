# How GitHub signs a webhook: one header with the HMAC-SHA256 of the body in hexadecimal digits. It takes any text as the secret.
# https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries
module Source::GithubSignature
  HEADER = "x-hub-signature-256"

  class << self
    def header = HEADER
    def new_secret = SecureRandom.base58(32)
    def flaw_in_secret(_) = nil

    def sign(webhook, secret)
      webhook.with_headers(HEADER => "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", secret, webhook.body)}")
    end

    def flaw_in(webhook)
      "The #{HEADER} header is missing." if webhook.headers[HEADER].blank?
    end

    def signed?(webhook, secret)
      ActiveSupport::SecurityUtils.secure_compare(sign(webhook, secret).headers[HEADER], webhook.headers[HEADER])
    end
  end
end
