class Source < ApplicationRecord
  include Checks, Deletable, Intake, Nameable, Recorded, Rotation

  RECENT_EVENTS = 50
  RECENT_BYTES = 2.megabytes

  # The name of a first source until its first webhook says what sends to it.
  FIRST_NAME = "Webhooks"

  has_secure_token
  encrypts :token, deterministic: true
  encrypts :signing_secret
  records_changes names: %i[ name ], shows: %i[ kind signature_check ], hides: %i[ token signing_secret ], skips: %i[ signing_secret_made ]
  has_many :events
  has_many :connections
  has_many :refused_requests
  has_many :shapes
  has_one :watch

  normalizes :kind, :signature_check, with: ->(key) { key.presence }
  normalizes :signing_secret, with: ->(secret) { secret.strip.presence }

  validates :kind, inclusion: { in: Kind::ALL.map(&:key), allow_nil: true }, unless: :watch
  validates :signature_check, inclusion: { in: Kind.signing.map(&:key), allow_nil: true }
  validates :kind, inclusion: { in: [ Kind::WATCHED.key ] }, if: :watch
  validates :signature_check, absence: true, if: :watch
  validate on: :signing_secret do
    errors.add(:base, "Turn on a signature check first.") if checker.nil?
    errors.add(:base, "Paste the secret first.") if signing_secret.nil?
  end

  before_create -> { self.kind ||= Kind::GENERIC.key }, if: -> { Source.exists? }
  before_save :replace_signing_secret, if: -> { signature_check_changed? && !signing_secret_changed? }
  after_update :recheck_refused_requests, if: -> { saved_change_to_signature_check? || saved_change_to_signing_secret? }

  def recent_events
    newest_events.fitting(RECENT_BYTES)
  end

  def newest_events
    events.where(id: events.newest_first.limit(RECENT_EVENTS))
  end

  def goes_along
    connections.includes(:source, :destination)
  end

  def why_not_back(name, side)
    "Its next webhook would say again what sends to it." if name == "kind" && side.value.nil?
  end

  # What sends to the source, or nil until its first webhook says so.
  def sender
    Kind.find(kind)
  end

  # The kind whose signature the source checks, or nil.
  def checker
    Kind.find(signature_check)
  end

  private
    def words_for(name, value)
      case name
      when "kind" then Kind.find(value)&.title || super
      when "signature_check" then Kind.find(value)&.title || super
      else super
      end
    end

    # Another check has another secret, and no old one.
    def replace_signing_secret
      self.signing_secret_made = checker.present? && !checker.makes_secret?
      self.signing_secret = (new_signing_secret if signing_secret_made)
      retired_credentials.secrets.each(&:destroy!)
    end
end
