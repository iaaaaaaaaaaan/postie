# How postie signs in at a watched URL. A secret is written and never shown, and only the place that it was pasted for gets it.
module Watch::SignIn
  extend ActiveSupport::Concern

  KINDS = { "none" => "No sign-in", "bearer" => "Bearer token", "basic" => "User and password", "header" => "A header of its own" }
  FIELDS = { "bearer" => %w[ token ], "basic" => %w[ user password ], "header" => %w[ header_name header_value ] }
  SECRETS = { "bearer" => %w[ token ], "basic" => %w[ user password ], "header" => %w[ header_value ] } # Some APIs take a key as the user.
  OWN_HEADERS = /\A(accept|accept-encoding|connection|content-length|host|if-modified-since|if-none-match|range|transfer-encoding|user-agent)\z/i
  ONE_LINE = { format: { without: /[\r\n\0]/, message: "must be one line" }, length: { maximum: 4096 } }

  # A scheme, a host and a port, or nil when the text is no address.
  def self.place(url)
    uri = URI(url)
    [ uri.scheme, uri.hostname&.downcase, uri.port ]
  rescue URI::InvalidURIError
    nil
  end

  included do
    serialize :credentials, coder: JSON, type: Hash
    encrypts :credentials
    store_accessor :credentials, *FIELDS.values.flatten

    # Nobody sees a secret again, so an empty one keeps what is saved.
    SECRETS.values.flatten.each do |secret|
      define_method(:"#{secret}=") do |value|
        next if value.blank?

        pasted << secret
        super(value.strip)
      end
    end

    after_save { pasted.clear }

    before_validation { credentials.slice!(*FIELDS.fetch(sign_in, [])) }

    validates :sign_in, inclusion: { in: KINDS.keys }
    validates :token, presence: true, **ONE_LINE, if: -> { sign_in == "bearer" }
    with_options if: -> { sign_in == "basic" } do
      validates :user, presence: true, length: { maximum: 4096 }, format: { without: /[:\r\n\0]/, message: "must be one line without a colon" }
      validates :password, presence: true, **ONE_LINE
    end
    with_options if: -> { sign_in == "header" } do
      validates :header_name, format: { with: /\A[a-z0-9-]{1,64}\z/i, message: "must be letters, digits and dashes" }
      validates :header_name, format: { without: OWN_HEADERS, message: "is one that postie sets itself" }
      validates :header_value, presence: true, **ONE_LINE
    end
    validate :secrets_stay_in_their_place, on: :update, if: :signs_in?
  end

  def signs_in?
    sign_in != "none"
  end

  def saved?(field)
    credentials_in_database[field.to_s].present?
  end

  def sign_in_headers
    case sign_in
    when "bearer" then { "authorization" => "Bearer #{token}" }
    when "basic" then { "authorization" => "Basic #{[ "#{user}:#{password}" ].pack("m0")}" }
    when "header" then { header_name.downcase => header_value }
    else {}
    end
  end

  private
    def pasted
      @pasted ||= Set.new
    end

    # Or a person could send the saved secrets to a place of their own, and read them there.
    def secrets_stay_in_their_place
      return if Watch::SignIn.place(url) == Watch::SignIn.place(url_was)

      SECRETS.fetch(sign_in, []).each do |secret|
        errors.add(secret, "must be pasted again, because postie gives the saved one to no other place") if saved?(secret) && pasted.exclude?(secret)
      end
    end
end
