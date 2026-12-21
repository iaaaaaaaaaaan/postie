# How postie signs in at a watched URL.
module Watch::SignIn
  extend ActiveSupport::Concern
  include SavedSecrets

  KINDS = { "none" => "No sign-in", "bearer" => "Bearer token", "basic" => "User and password", "header" => "A header of its own" }
  FIELDS = { "bearer" => %w[ token ], "basic" => %w[ user password ], "header" => %w[ header_name header_value ] }
  SECRETS = { "bearer" => %w[ token ], "basic" => %w[ user password ], "header" => %w[ header_value ] } # Some APIs take a key as the user.
  SHOWN = FIELDS.values.flatten - SECRETS.values.flatten
  OWN_HEADERS = /\A(accept|accept-encoding|connection|content-length|host|if-modified-since|if-none-match|range|transfer-encoding|user-agent)\z/i
  ONE_LINE = { format: { without: /[\r\n\0]/, message: "must be one line" }, length: { maximum: 4096 } }

  included do
    serialize :credentials, coder: JSON, type: Hash
    encrypts :credentials
    store_accessor :credentials, *FIELDS.values.flatten

    SECRETS.values.flatten.each { takes_secret it }

    before_validation do
      credentials.slice!(*FIELDS.fetch(sign_in, []))
      credentials.transform_values! { it&.strip }
    end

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
  end

  def signs_in?
    sign_in != "none"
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
    def saved_fields = credentials_in_database
    def used_secrets = SECRETS.fetch(sign_in, [])
    def addresses = [ [ url, url_was ] ]
end
