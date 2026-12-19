# Signs a request, so that the other side can tell postie's from anyone else's, and a repeat from a new one.
module Destination::Signing
  private
    # With several secrets, one of the signatures has to be right.
    def signature_headers(id, body, *secrets)
      timestamp = Time.current.to_i
      signatures = secrets.map { |secret| "v1,#{[ OpenSSL::HMAC.digest("SHA256", key_in(secret), "#{id}.#{timestamp}.#{body}") ].pack("m0")}" }

      { "webhook-id" => id, "webhook-timestamp" => timestamp.to_s, "webhook-signature" => signatures.join(" ") }
    end

    def key_in(secret)
      secret.delete_prefix("whsec_").unpack1("m")
    end
end
