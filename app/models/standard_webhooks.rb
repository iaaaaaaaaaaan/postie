# How postie signs what it sends, and checks what it receives:
# https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md
module StandardWebhooks
  ID = "webhook-id"
  TIMESTAMP = "webhook-timestamp"
  SIGNATURE = "webhook-signature"

  TOLERANCE = 5.minutes
  SECRET_PREFIX = /\A(?:v1,)?whsec_/

  NOT_A_SECRET = "That is not a Standard Webhooks secret. It is base64 text, usually after whsec_."
  PUBLIC_KEY = "That is a public key, and postie does not check signatures that are made with a private key. " \
    "Ask the sender for a secret, usually with whsec_ in front."

  class << self
    def header
      SIGNATURE
    end

    def new_secret
      "whsec_#{SecureRandom.base64(24)}"
    end

    def new_id
      "msg_#{SecureRandom.base58(27)}"
    end

    def flaw_in_secret(secret)
      if secret.start_with?("whpk_")
        PUBLIC_KEY
      elsif !base64?(secret.sub(SECRET_PREFIX, ""))
        NOT_A_SECRET
      end
    end

    def sign(webhook, secret)
      webhook.with_headers headers(id: new_id, body: webhook.body, secret:)
    end

    def headers(id:, body:, secret:, at: Time.current)
      timestamp = at.to_i.to_s
      { ID => id, TIMESTAMP => timestamp, SIGNATURE => signature(id, timestamp, body, secret) }
    end

    # A service that signs in its own way sends none of the three headers.
    def missing_from(headers)
      [ ID, TIMESTAMP, SIGNATURE ].find { |name| headers[name].blank? }
    end

    def flaw_in(webhook)
      missing = missing_from(webhook.headers)

      if missing
        "The #{missing} header is missing."
      else
        flaw_in_time(webhook) || flaw_in_version(webhook)
      end
    end

    # A sender that replaces its secret signs with both, so the header can have several signatures.
    def signed?(webhook, secret)
      id, timestamp = webhook.headers.values_at(ID, TIMESTAMP)
      expected = signature(id, timestamp, webhook.body, secret)

      signatures_of(webhook).any? { |given| ActiveSupport::SecurityUtils.secure_compare(expected, given) }
    end

    private
      # Some senders leave out the = at the end.
      def base64?(text)
        padded = text.ljust(text.size.ceildiv(4) * 4, "=")
        !padded.unpack1("m0").empty?
      rescue ArgumentError
        false
      end

      # A webhook that somebody kept and sends again is too old.
      def flaw_in_time(webhook)
        sent_at = Integer(webhook.headers[TIMESTAMP], 10, exception: false)
        received_at = webhook.received_at.to_i

        if sent_at.nil?
          "The #{TIMESTAMP} header is not a time in seconds."
        elsif sent_at < received_at - TOLERANCE
          "The #{TIMESTAMP} is more than #{TOLERANCE.inspect} before the webhook came."
        elsif sent_at > received_at + TOLERANCE
          "The #{TIMESTAMP} is more than #{TOLERANCE.inspect} after the webhook came."
        end
      end

      def flaw_in_version(webhook)
        if signatures_of(webhook).none? { |signature| signature.start_with?("v1,") }
          "The #{SIGNATURE} header has no signature of version v1."
        end
      end

      def signatures_of(webhook)
        webhook.headers[SIGNATURE].split
      end

      # A body can have 25 MiB, so nothing copies it.
      def signature(id, timestamp, body, secret)
        key = secret.sub(SECRET_PREFIX, "").unpack1("m")
        mac = OpenSSL::HMAC.new(key, "SHA256")
        mac << "#{id}.#{timestamp}."
        mac << body

        "v1,#{[ mac.digest ].pack("m0")}"
      end
  end
end
