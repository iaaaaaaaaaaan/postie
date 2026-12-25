# A service of AWS, or one that speaks its API. An access key signs each request, so its secret never goes along.
# https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv-create-signed-request.html
module Destination::OverAws
  extend ActiveSupport::Concern
  include Destination::OverHttp

  # Such as acme.s3.us-east-1.amazonaws.com. Other hosts of amazonaws.com can be anyone's.
  AMAZON = /(?:\A|\.)(?:s3|sqs)(?:[.-](?:dualstack\.)?[a-z]{2}(?:-[a-z]+)+-\d+)?\.(amazonaws\.com(?:\.cn)?)\z/

  # AWS writes some of them with "Exception" at the end, and some without.
  SLOW_DOWN = %w[ RequestThrottled Throttling ThrottledException ThrottlingException KmsThrottled TooManyRequestsException SlowDown RequestTimeout ]
  REFUSALS = {
    "InvalidClientTokenId" => "It does not know this access key ID. Someone deleted the key, or turned it off.",
    "SignatureDoesNotMatch" => "The secret access key does not belong to this access key ID. Paste both again.",
    "RequestTimeTooSkewed" => "The clock of postie's server is wrong. Whoever runs this server sets it."
  }
  REFUSALS["InvalidAccessKeyId"] = REFUSALS["UnrecognizedClientException"] = REFUSALS["InvalidClientTokenId"]
  REFUSALS["InvalidSignatureException"] = REFUSALS["SignatureDoesNotMatch"]
  REFUSALS["RequestExpired"] = REFUSALS["RequestTimeTooSkewed"]
  REFUSALS.freeze

  class_methods do
    def takes_access_key(id, rule:, hint:, more:)
      setup(:access_key_id, as: :text, label: "Access key ID", placeholder: "AKIA…", hint:, more:)
      setup :secret_access_key, as: :password, label: "Secret access key", secret: true, hint: "AWS shows it once, when someone makes the key."

      validates :access_key_id, format: { with: id, message: rule }
      validates :access_key_id, format: { without: /\AASIA[A-Z0-9]{16}\z/, message: "must not be a temporary one. A key that starts with ASIA ends within hours" }
      validates :secret_access_key, format: { with: /\A[!-~]{8,128}\z/, message: "must be letters, digits and marks, without spaces" }
    end
  end

  private
    # Every bucket and queue of Amazon is in one place: a key is good for all of them, and AWS shows its secret only once.
    def place_of(url)
      scheme, host, port = super
      [ scheme, host[AMAZON, 1] || host, port ] if host
    end

    def signed(method, uri, headers, body, service:, region:, **options)
      signer = ::Aws::Sigv4::Signer.new(service:, region:, access_key_id: needed(:access_key_id), secret_access_key: needed(:secret_access_key), unsigned_headers: %w[ user-agent ], **options)
      signature = signer.sign_request(http_method: method, url: uri, headers:, body:)

      Destination::OverHttp::Request.new(method, uri, { "user-agent" => "postie/1.0", **headers, **signature.headers }, body)
    end

    def busy?(response, body)
      super || SLOW_DOWN.include?(error_in(body))
    end

    def secrets = [ secret_access_key ]

    # The signature alone. The names and the scope around it are ordinary words of every other text.
    def credentials_in(headers)
      headers["authorization"].scan(/Signature=(\h+)/).flatten
    end

    def meaning(code, body)
      REFUSALS[error_in(body)] || super
    end

    def fault(code, body)
      case error_in(body)
      when "RequestTimeTooSkewed", "RequestExpired" then :setup
      when "AccessDenied", "AccessDeniedException", "KmsAccessDenied", *REFUSALS.keys then :credential
      else super
      end
    end
end
