# A URL that postie can send a request to: web_url: true, or web_url: { https: true } for one that needs TLS.
class WebUrlValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    uri = URI.parse(value.to_s)
    record.errors.add(attribute, host_missing) unless uri.is_a?(options[:https] ? URI::HTTPS : URI::HTTP) && uri.hostname.present?
    record.errors.add(attribute, "must not have a user and a password. Pick how postie signs in instead") if uri.userinfo
    record.errors.add(attribute, "must not have a part after #. No request carries it") if uri.fragment
  rescue URI::InvalidURIError
    record.errors.add(attribute, "is not a URL that a request can use. Encode a character like | as %7C, and write a host like bücher.example with its xn-- name")
  end

  private
    def host_missing
      "must be an https:// #{"or http:// " unless options[:https]}URL with a host"
    end
end
