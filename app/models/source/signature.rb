# How a sender signs a webhook: one header with the HMAC-SHA256 of the body, made with a secret.
class Source::Signature
  attr_reader :header

  def initialize(header:, prefix: "", encoding: :hexdigest)
    @header, @prefix, @encoding = header, prefix, encoding
  end

  # The value of the header, as the sender writes it.
  def write(body, secret:, at: Time.current)
    "#{@prefix}#{hmac(body, secret)}"
  end

  # Why the value does not prove that the sender has the secret, or nil. Without at, the age of the signature does not count.
  def fault(value, body, secret:, at: nil)
    "The signature did not match." unless same?(write(body, secret:), value)
  end

  private
    def hmac(text, secret)
      OpenSSL::HMAC.public_send(@encoding, "SHA256", secret, text)
    end

    def same?(expected, given)
      ActiveSupport::SecurityUtils.secure_compare(expected, given)
    end
end
