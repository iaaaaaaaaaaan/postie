# How a sender signs a webhook: one header with an HMAC of the body, made with a secret.
class Source::Signature
  attr_reader :header

  def initialize(header:, prefix: "", encoding: :hexdigest, digest: "SHA256", covers_url: false)
    @header, @prefix, @encoding, @digest, @covers_url = header, prefix, encoding, digest, covers_url
  end

  # The value of the header, as the sender writes it.
  def write(body, secret:, url: nil, at: Time.current)
    "#{@prefix}#{hmac(signed(body, url), secret)}"
  end

  # Why the value does not prove that the sender has the secret, or nil. The sender can have sent the body to any of the
  # URLs. Without at, the age of the signature does not count.
  def fault(value, body, secret:, urls: [ nil ], at: nil)
    "The signature did not match." if urls.none? { |url| same?(write(body, secret:, url:), value) }
  end

  private
    def signed(body, url)
      @covers_url ? "#{body}#{url}" : body
    end

    def hmac(text, secret)
      OpenSSL::HMAC.public_send(@encoding, @digest, secret, text)
    end

    def same?(expected, given)
      ActiveSupport::SecurityUtils.secure_compare(expected, given)
    end
end
