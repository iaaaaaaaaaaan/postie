# How a sender signs a webhook: one header with the HMAC-SHA256 of the body in hexadecimal digits, made with a secret.
class Source::Signature
  attr_reader :header

  def initialize(header:, prefix: "")
    @header, @prefix = header, prefix
  end

  # The value of the header, as the sender writes it.
  def write(body, secret:)
    "#{@prefix}#{OpenSSL::HMAC.hexdigest("SHA256", secret, body)}"
  end

  # Whether the value proves that the sender has the secret.
  def proves?(value, body, secret:)
    ActiveSupport::SecurityUtils.secure_compare(write(body, secret:), value)
  end
end
