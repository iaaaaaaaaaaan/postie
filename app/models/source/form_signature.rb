# A signature that covers the URL, then each form field by its name, in order, with nothing between them. For a body of
# another type, the query of the URL has its SHA-256 in bodySHA256, and the signature covers only the URL.
class Source::FormSignature < Source::Signature
  # The sender is not consistent about a port that the URL need not name, so both count.
  def fault(value, body, secret:, urls: [ nil ], at: nil)
    urls = urls.select { |url| [ nil, Digest::SHA256.hexdigest(body) ].include?(digest_in(url)) }

    super(value, body, secret:, urls: urls.flat_map { |url| with_and_without_port(url) }, at:)
  rescue Rack::QueryParser::InvalidParameterError, Rack::QueryParser::QueryLimitError
    "The signature did not match."
  end

  private
    def signed(body, url)
      digest_in(url) ? url : "#{url}#{fields(body).join}"
    end

    def digest_in(url)
      url.to_s[/[?&]bodySHA256=([^&]*)/, 1]
    end

    def fields(body)
      Rack::Utils.parse_query(body).sort.flat_map do |name, value|
        values = value.is_a?(Array) ? value : [ value ]
        values.map(&:to_s).uniq.sort.map { name + it }
      end
    end

    def with_and_without_port(url)
      scheme, host, rest = url.to_s.match(%r{\A(https?)://([^/:?]+)(?::\d+)?(.*)\z}m)&.captures
      return [ url ] unless scheme

      [ url, "#{scheme}://#{host}#{rest}", "#{scheme}://#{host}:#{scheme == "https" ? 443 : 80}#{rest}" ].uniq
    end
end
