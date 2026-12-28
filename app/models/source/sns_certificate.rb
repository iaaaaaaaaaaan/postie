# postie trusts it because it comes over HTTPS from the host of Amazon SNS in the region of the topic.
class Source::SnsCertificate
  TIME_LIMIT = 5.seconds # Amazon SNS waits 15 seconds for the answer to a message.

  class Unavailable < StandardError; end

  class << self
    # The address has a digest of the certificate, so what is there never changes.
    def at(url)
      certificate = Rails.cache.fetch([ "sns_certificate", url ]) do
        Deadline.within(TIME_LIMIT) { Deadline.enforce { download(url) } }
      end
      new(certificate)
    rescue *OutboundHttp::NO_ANSWER, OutboundHttp::Refused
      raise Unavailable, "#{needed_from url}, and got no answer."
    rescue OpenSSL::X509::CertificateError
      raise Unavailable, "#{needed_from url}, and got something else."
    end

    private
      def download(url)
        uri = URI(url)
        response = OutboundHttp.start(uri.host, uri.port, use_ssl: true) { |http| http.get(uri.path) }
        raise Unavailable, "#{needed_from url}, and the answer was #{response.code}." unless response.is_a?(Net::HTTPOK)

        OpenSSL::X509::Certificate.new(response.body)
      end

      def needed_from(url)
        "postie needs a certificate from #{URI(url).host} to check the signature"
      end
  end

  def initialize(certificate)
    @certificate = certificate
  end

  def valid_at?(time)
    time.between?(@certificate.not_before, @certificate.not_after)
  end

  def signed?(text, signature, digest)
    @certificate.public_key.verify(digest, signature, text)
  end
end
