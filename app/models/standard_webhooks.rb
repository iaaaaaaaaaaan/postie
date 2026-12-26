# How a webhook is signed and checked, both what postie sends and what it receives:
# https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md
#
# The id stays the same when a sender tries again, and the timestamp does not. While a sender replaces its secret it signs with
# both, so there can be several signatures. postie reads those of version v1, and none that is made with a private key.
module StandardWebhooks
  HEADER = "webhook-signature"
  TOLERANCE = 5.minutes
  PREFIX = /\A(?:v1,)?whsec_/ # of a secret, where a sender shows one
  NOT_A_SECRET = "That is not a Standard Webhooks secret. It is base64 text, usually after whsec_."
  PUBLIC_KEY = "That is a public key, and postie does not check signatures that are made with a private key. Ask the sender for a secret, usually with whsec_ in front."

  class << self
    def header = HEADER
    def new_secret = "whsec_#{SecureRandom.base64(24)}"

    # Why this cannot be the secret of a sender, or nil. Some leave out the = at its end.
    def flaw_in_secret(text)
      return PUBLIC_KEY if text.start_with?("whpk_")

      base64 = text.sub(PREFIX, "")
      NOT_A_SECRET if base64.ljust(base64.size.ceildiv(4) * 4, "=").unpack1("m0").empty?
    rescue ArgumentError
      NOT_A_SECRET
    end

    def headers(id:, body:, secret:, at: Time.current)
      { "webhook-id" => id, "webhook-timestamp" => at.to_i.to_s, HEADER => signature(id, at.to_i, body, secret) }
    end

    def sign(webhook, secret)
      webhook.with_headers headers(id: webhook.headers["webhook-id"] || new_id, body: webhook.body, secret:)
    end

    def new_id = "msg_#{SecureRandom.base58(27)}"

    # The first of the three headers that is not there, or nil. A service that signs in its own way sends none of them.
    def missing_from(headers)
      [ "webhook-id", "webhook-timestamp", HEADER ].find { headers[it].blank? }
    end

    # Why the signature in its headers cannot count, whatever the secret is, or nil. A webhook that somebody kept and sends
    # again is too old.
    def flaw_in(webhook)
      missing = missing_from(webhook.headers)
      return "The #{missing} header is missing." if missing

      sent_at = Integer(webhook.headers["webhook-timestamp"], 10, exception: false)

      if sent_at.nil? then "The webhook-timestamp header is not a time in seconds."
      elsif sent_at < webhook.received_at.to_i - TOLERANCE then "The webhook-timestamp is more than #{TOLERANCE.inspect} before the webhook came."
      elsif sent_at > webhook.received_at.to_i + TOLERANCE then "The webhook-timestamp is more than #{TOLERANCE.inspect} after the webhook came."
      elsif webhook.headers[HEADER].split.none? { it.start_with?("v1,") } then "The #{HEADER} header has no signature of version v1."
      end
    end

    def signed?(webhook, secret)
      expected = signature(*webhook.headers.values_at("webhook-id", "webhook-timestamp"), webhook.body, secret)

      webhook.headers[HEADER].split.any? { ActiveSupport::SecurityUtils.secure_compare(expected, it) }
    end

    private
      # A body can have 25 MiB, so nothing copies it.
      def signature(id, timestamp, body, secret)
        mac = OpenSSL::HMAC.new(secret.sub(PREFIX, "").unpack1("m"), "SHA256")
        mac << "#{id}.#{timestamp}." << body

        "v1,#{[ mac.digest ].pack("m0")}"
      end
  end
end
