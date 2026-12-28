# Any URL that takes a request. Each request is signed, so the endpoint can tell postie's from anyone else's.
class Destination::Http < Destination
  SIGN_INS = {
    "none" => "No sign-in",
    "bearer" => "Bearer token",
    "basic" => "User and password",
    "header" => "A header of its own"
  }
  HEADER_NAME = /\A[a-z0-9-]{1,64}\z/i
  OWN_HEADERS = Regexp.union(
    /\Awebhook-(id|timestamp|signature)\z/i,
    /\Ax-postie-/i,
    /\A(host|connection|content-length|content-type|transfer-encoding|user-agent)\z/i
  )
  SHORTEST_KEY = 16 # characters. A shorter user is a name, such as "postie", which is in too many other texts.
  LIMIT = { length: { maximum: 4096 } }
  ONE_LINE = { format: { without: /[\r\n\0]/, message: "must be one line" }, **LIMIT }
  ONE_LINE_WITHOUT_COLON = { format: { without: /[:\r\n\0]/, message: "must be one line without a colon" }, **LIMIT }

  setup :url, as: :url, label: "Endpoint URL", placeholder: "https://api.example.com/webhooks",
    hint: "postie sends each event here as a signed POST. Use http:// only inside your own network, where nobody can " \
      "read the event on its way."
  setup :sign_in, as: :select, label: "Sign in", choices: SIGN_INS
  setup :token, as: :password, label: "Token", secret: true, only: { sign_in: "bearer" }
  setup :user, as: :password, label: "User", secret: true, only: { sign_in: "basic" },
    hint: "Hidden like a password, because some services take a key here."
  setup :password, as: :password, label: "Password", secret: true, only: { sign_in: "basic" }
  setup :header_name, as: :text, label: "Header name", placeholder: "x-api-key", only: { sign_in: "header" }
  setup :header_value, as: :password, label: "Header value", secret: true, only: { sign_in: "header" }
  setup :most_per_second, as: :number, label: "Most requests a second", placeholder: "No limit", optional: true,
    hint: "postie then sends one request at a time, oldest first, and no faster than this."
  store_accessor :config, :signing_secret

  validates :url, web_url: true
  validates :sign_in, inclusion: { in: SIGN_INS.keys }
  validates :token, presence: true, **ONE_LINE, if: -> { sign_in == "bearer" }
  validates :user, presence: true, **ONE_LINE_WITHOUT_COLON, if: -> { sign_in == "basic" }
  validates :password, presence: true, **ONE_LINE, if: -> { sign_in == "basic" }
  with_options if: -> { sign_in == "header" } do
    validates :header_name, format: { with: HEADER_NAME, message: "must be letters, digits and dashes" }
    validates :header_name, format: { without: OWN_HEADERS, message: "is one that postie sets itself" }
    validates :header_value, presence: true, **ONE_LINE
  end

  validates :most_per_second, allow_blank: true, format: {
    with: /\A([1-9]\d{0,2}|1000)\z/,
    message: "must be a whole number from 1 to 1000, or empty for no limit"
  }

  before_create { self.signing_secret = StandardWebhooks.new_secret }

  def self.title
    "HTTP endpoint"
  end

  def self.who
    "the endpoint"
  end

  def self.taken
    "accepted"
  end

  def self.field
    "body"
  end

  def self.for_program?
    true
  end

  def signed?
    true
  end

  def rate
    most_per_second.presence&.to_i
  end

  def sign_in
    super || "none"
  end

  def replace_signing_secret
    update!(signing_secret: StandardWebhooks.new_secret)
  end

  private
    def request_for(message)
      body = message.payload["body"]
      headers = {
        "content-type" => type_of(body, message.event),
        "user-agent" => "postie/1.0",
        "x-postie-event" => message.event.id.to_s,
        "x-postie-source" => message.event.source.name.squish,
        **sign_in_headers,
        **StandardWebhooks.headers(id: message.id, body:, secret: signing_secret)
      }

      Request.new(uri_of(url), headers, body)
    end

    def sign_in_headers
      case sign_in
      when "bearer"
        { "authorization" => "Bearer #{token}" }
      when "basic"
        { "authorization" => "Basic #{basic}" }
      when "header"
        { header_name.downcase => header_value }
      else
        {}
      end
    end

    def basic
      [ "#{user}:#{password}" ].pack("m0")
    end

    def credential?(name)
      sign_in_headers.key?(name)
    end

    def secrets
      [
        token,
        *named_values(token),
        (basic if sign_in == "basic"),
        *secrets_of_basic(user, password),
        *header_value_and_parts,
        signing_secret,
        signing_secret&.delete_prefix("whsec_")
      ]
    end

    # Many services take a key as the user, with any password.
    def secrets_of_basic(user, password)
      user_is_key = user.to_s.size >= SHORTEST_KEY
      [ (user if user_is_key), password ]
    end

    # An endpoint can also repeat a part of it: the token after "Bearer", the password in "Basic", or the value of a
    # cookie.
    def header_value_and_parts
      header = header_value.to_s
      scheme, credential = header.split(" ", 2)
      password, user = decoded(credential).split(":", 2).reverse if scheme&.casecmp?("basic")

      [ header, credential, *named_values(header), *secrets_of_basic(user, password) ]
    end

    def named_values(text)
      text.to_s.scan(/=\s*"?([^;,\s"]+)/).flatten
    end

    def decoded(credential)
      credential.to_s.unpack1("m").force_encoding(Encoding::UTF_8).scrub
    end
end
