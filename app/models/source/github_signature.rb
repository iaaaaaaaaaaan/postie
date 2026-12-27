# https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries
module Source::GithubSignature
  HEADER = "x-hub-signature-256"

  class << self
    def header
      HEADER
    end

    def new_secret
      SecureRandom.base58(32)
    end

    # GitHub takes any text as the secret.
    def flaw_in_secret(secret)
      nil
    end

    def sign(webhook, secret)
      webhook.with_headers(HEADER => signature(webhook, secret))
    end

    def flaw_in(webhook)
      "The #{HEADER} header is missing." if webhook.headers[HEADER].blank?
    end

    def signed?(webhook, secret)
      ActiveSupport::SecurityUtils.secure_compare(signature(webhook, secret), webhook.headers[HEADER])
    end

    private
      def signature(webhook, secret)
        "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", secret, webhook.body)}"
      end
  end
end
