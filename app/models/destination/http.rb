# Any URL that takes a request. Each request is signed, so the endpoint can tell postie's from anyone else's.
class Destination::Http < Destination
  include OverHttp

  SIGN_INS = { "none" => "No sign-in", "bearer" => "Bearer token", "basic" => "User and password", "header" => "A header of its own" }
  METHODS = %w[ POST PUT PATCH DELETE ]
  HEADER_NAME = /\A[a-z0-9-]{1,64}\z/i
  OWN_HEADERS = /\A(webhook-(id|timestamp|signature)|x-postie-.*|host|connection|content-length|transfer-encoding)\z/i
  HEADERS_LIMIT = 64.kilobytes # of all that a transform sets, since postie looks for its credentials in every text it keeps
  ONE_LINE = { format: { without: /[\r\n\0]/, message: "must be one line" }, length: { maximum: 4096 } }
  PATH = "The path goes under the endpoint URL, like /orders/42."

  setup :url, as: :url, label: "Endpoint URL", placeholder: "https://api.example.com/webhooks",
    hint: "postie sends each event here as a signed POST. Use http:// only inside your own network, where nobody can read the event on its way."
  setup :sign_in, as: :select, label: "Sign in", choices: SIGN_INS
  setup :token, as: :password, label: "Token", secret: true, only: { sign_in: "bearer" }
  setup :user, as: :text, label: "User", only: { sign_in: "basic" }
  setup :password, as: :password, label: "Password", secret: true, only: { sign_in: "basic" }
  setup :header_name, as: :text, label: "Header name", placeholder: "x-api-key", only: { sign_in: "header" }
  setup :header_value, as: :password, label: "Header value", secret: true, only: { sign_in: "header" }
  store_accessor :config, :signing_secret

  validate :url_names_a_host
  validates :sign_in, inclusion: { in: SIGN_INS.keys }
  validates :token, presence: true, **ONE_LINE, if: -> { sign_in == "bearer" }
  validates :user, presence: true, format: { without: /[:\r\n\0]/, message: "must be one line without a colon" }, length: { maximum: 200 }, if: -> { sign_in == "basic" }
  validates :password, presence: true, **ONE_LINE, if: -> { sign_in == "basic" }
  with_options if: -> { sign_in == "header" } do
    validates :header_name, format: { with: HEADER_NAME, message: "must be letters, digits and dashes" }
    validates :header_name, format: { without: Regexp.union(OWN_HEADERS, /\A(content-type|user-agent)\z/i), message: "is one that postie sets itself" }
    validates :header_value, presence: true, **ONE_LINE
  end

  before_create { self.signing_secret = new_signing_secret }

  def self.title = "HTTP endpoint"
  def self.who = "the endpoint"
  def self.taken = "accepted"

  def signed? = true
  def sign_in = super || "none"

  def replace_signing_secret
    update!(signing_secret: new_signing_secret)
  end

  private
    # 24 random bytes in base64, as the libraries that check these headers read a secret.
    def new_signing_secret
      "whsec_#{SecureRandom.base64(24)}"
    end

    def url_names_a_host
      uri = URI.parse(url.to_s)
      errors.add(:url, "must be an https:// or http:// URL with a host") unless uri.is_a?(URI::HTTP) && uri.hostname.present?
      errors.add(:url, "must not have a user and a password. Pick how postie signs in instead") if uri.userinfo
      errors.add(:url, "must not have a part after #. No request carries it") if uri.fragment
    rescue URI::InvalidURIError
      errors.add(:url, "must be an https:// or http:// URL with a host")
    end

    # A transform can be JavaScript of a person, so this takes nothing for granted that edges.js checked.
    def request_for(message)
      payload = message.payload
      body = payload["body"]
      method = payload.fetch("method", "POST")
      raise Destination::Unsendable, "The body is empty." if body.blank? && body != false && !body.is_a?(Enumerable)
      raise Destination::Unsendable, "The method is POST, PUT, PATCH or DELETE." unless METHODS.include?(method)

      body = JSON.generate(body) unless body.is_a?(String)
      timestamp = Time.current.to_i
      headers = {
        "content-type" => json?(body) ? "application/json" : "text/plain; charset=utf-8",
        "user-agent" => "postie/1.0",
        "x-postie-event" => message.event.id.to_s,
        "x-postie-source" => message.event.source.name.squish,
        **headers_of(payload), **sign_in_headers,
        "webhook-id" => message.id, "webhook-timestamp" => timestamp.to_s, "webhook-signature" => sign("#{message.id}.#{timestamp}.#{body}")
      }

      Request.new(method, uri_under(payload["path"]), headers, body)
    end

    def json?(text)
      JSON.parse(text, allow_duplicate_key: true)
      true
    rescue JSON::ParserError
      false
    end

    def sign(content)
      key = signing_secret.delete_prefix("whsec_").unpack1("m")

      "v1,#{[ OpenSSL::HMAC.digest("SHA256", key, content) ].pack("m0")}"
    end

    def sign_in_headers
      case sign_in
      when "bearer" then { "authorization" => "Bearer #{token}" }
      when "basic" then { "authorization" => "Basic #{basic}" }
      when "header" then { header_name.downcase => header_value }
      else {}
      end
    end

    def basic
      [ "#{user}:#{password}" ].pack("m0")
    end

    def headers_of(payload)
      headers = payload.fetch("headers", {})
      raise Destination::Unsendable, "Headers are an object of names and values." unless headers.is_a?(Hash)

      headers = headers.to_h { |name, value| [ name.to_s.downcase, value.to_s ] }
      raise Destination::Unsendable, "The headers are larger than #{HEADERS_LIMIT / 1.kilobyte} KB." if headers.sum { |name, value| name.bytesize + value.bytesize } > HEADERS_LIMIT

      headers.each do |name, value|
        raise Destination::Unsendable, "#{name.inspect} is not a header name." unless name.match?(HEADER_NAME)
        raise Destination::Unsendable, "postie sets #{name} itself." if name.match?(OWN_HEADERS)
        raise Destination::Unsendable, "The header #{name} must be one line." if value.match?(/[\r\n\0]/)
      end
    end

    # The endpoint URL with a path under it, which can leave neither its host nor its own path.
    def uri_under(path)
      uri = URI(url)
      return uri if path.blank?

      path, query = path.to_s.split("?", 2)
      raise Destination::Unsendable, PATH if path.match?(/\A\w+:/) || URI.decode_uri_component(path).split(%r{[/\\]}).include?("..")

      uri.path = "#{uri.path.chomp("/")}/#{path.sub(%r{\A/+}, "")}" if path.present?
      uri.query = [ uri.query, query ].compact_blank.join("&").presence
      uri
    rescue URI::Error, ArgumentError
      raise Destination::Unsendable, PATH
    end

    def credential?(name)
      super || name == header_name&.downcase
    end

    def secrets
      [ token, password, header_value, (basic if sign_in == "basic"), signing_secret, signing_secret&.delete_prefix("whsec_") ]
    end
end
