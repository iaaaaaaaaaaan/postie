# A URL that postie can send a request to.
class WebUrlValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    uri = URI.parse(value.to_s)
    unless uri.is_a?(URI::HTTP) && uri.hostname.present?
      record.errors.add(attribute, "must be an https:// or http:// URL with a host")
    end
    record.errors.add(attribute, "must not have a user and a password. Pick how postie signs in instead") if uri.userinfo
    record.errors.add(attribute, "must not have a part after #. No request carries it") if uri.fragment
  rescue URI::Error
    record.errors.add(attribute, "is not a URL that a request can use. Encode a character like | as %7C, and write a host like bücher.example with its xn-- name")
  end
end
