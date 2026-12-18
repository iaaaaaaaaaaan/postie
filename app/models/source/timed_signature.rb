# A signature that covers the time it was made too, so nobody can send an old webhook again. The header reads
# t=1798765432,v1=5f8a…, has one v1 for each secret while the sender replaces its secret, and can have other entries.
class Source::TimedSignature < Source::Signature
  def initialize(tolerance:, **)
    super(**)
    @tolerance = tolerance
  end

  def write(body, secret:, url: nil, at: Time.current)
    "t=#{at.to_i},v1=#{hmac("#{at.to_i}.#{body}", secret)}"
  end

  def fault(value, body, secret:, urls: [ nil ], at: nil)
    entries = value.split(",").map { |entry| entry.strip.split("=", 2) }
    made_at = entries.assoc("t")&.last.to_s
    expected = hmac("#{made_at}.#{body}", secret)

    if entries.none? { |name, signature| name == "v1" && same?(expected, signature.to_s) }
      "The signature did not match."
    elsif at && made_at.to_i < (at - @tolerance).to_i
      "The signature is more than #{@tolerance.inspect} old."
    end
  end
end
