class Source < ApplicationRecord
  include Checks, Intake, Rotation

  RECENT_EVENTS = 50
  RECENT_BYTES = 2.megabytes

  # The name of a first source until its first webhook says what sends to it.
  FIRST_NAME = "Webhooks"

  TOKEN_LENGTH = 24

  has_secure_token length: TOKEN_LENGTH
  encrypts :token, deterministic: true
  encrypts :signing_secret
  has_many :events
  has_many :connections
  has_many :refused_requests
  has_one :watch

  normalizes :kind, :signature_check, with: ->(key) { key.presence }
  normalizes :signing_secret, with: ->(secret) { secret.strip.presence }

  validates :name, presence: true
  validates :kind, inclusion: { in: [ *Kind::ALL, Kind::MAIL ].map(&:key), allow_nil: true }, unless: :watch
  validates :signature_check, inclusion: { in: Kind.signing.map(&:key), allow_nil: true }
  validates :kind, inclusion: { in: [ Kind::WATCHED.key ] }, if: :watch
  validates :signature_check, absence: true, if: -> { watch || mail? }
  validates :kind, comparison: { equal_to: :kind_in_database, message: "cannot change" }, on: :update, if: -> { [ kind, kind_in_database ].include?(Kind::MAIL.key) }
  validate on: :signing_secret do
    errors.add(:base, "Turn on a signature check first.") if checker.nil?
    errors.add(:base, "Paste the secret first.") if signing_secret.nil?
  end

  before_create -> { self.kind ||= Kind::GENERIC.key }, if: -> { Source.exists? }
  before_save :replace_signing_secret, if: -> { signature_check_changed? && !signing_secret_changed? }
  after_update :recheck_refused_requests, if: -> { saved_change_to_signature_check? || saved_change_to_signing_secret? }

  # In lower case, because a token is also the name in a mail address, and services write those in lower case.
  def self.generate_unique_secure_token(length:)
    SecureRandom.base36(length)
  end

  def recent_events
    newest_events.fitting(RECENT_BYTES)
  end

  def newest_events
    events.where(id: events.newest_first.limit(RECENT_EVENTS))
  end

  # What sends to the source, or nil until its first webhook says so.
  def sender
    Kind.find(kind)
  end

  def mail?
    sender == Kind::MAIL
  end

  # What a person knows the token by.
  def token_name
    mail? ? "address" : "URL"
  end

  # Where the source gets its mail, or nil while postie gets none.
  def mail_address
    domain = Rails.configuration.x.inbound_mail.domain
    "#{token}@#{domain}" if domain
  end

  # When a mail server last brought a mail, whether postie took it or refused it. It never brings a sample.
  def last_mail_at
    [ events, refused_requests ].filter_map { it.where(request_method: InboundMail::METHOD).newest_first.pick(:created_at) }.max
  end

  # The kind whose signature the source checks, or nil.
  def checker
    Kind.find(signature_check)
  end

  private
    # Another check has another secret, and no old one.
    def replace_signing_secret
      self.signing_secret_made = checker.present? && !checker.makes_secret?
      self.signing_secret = (new_signing_secret if signing_secret_made)
      retired_credentials.secrets.delete_all
    end
end
