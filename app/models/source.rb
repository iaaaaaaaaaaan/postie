class Source < ApplicationRecord
  include Intake

  RECENT_EVENTS = 50
  RECENT_BYTES = 2.megabytes

  # The name of a first source until its first webhook says what sends to it.
  FIRST_NAME = "Webhooks"

  has_secure_token
  encrypts :token, deterministic: true
  encrypts :signing_secret
  has_many :events
  has_many :connections
  has_many :refused_requests

  normalizes :kind, :signature_check, with: ->(key) { key.presence }
  normalizes :signing_secret, with: ->(secret) { secret.strip.presence }

  validates :name, presence: true
  validates :kind, inclusion: { in: Kind::ALL.map(&:key), allow_nil: true }
  validates :signature_check, inclusion: { in: Kind.signing.map(&:key), allow_nil: true }
  validate on: :signing_secret do
    errors.add(:base, "Turn on a signature check first.") if checker.nil?
    errors.add(:base, "Paste the secret first.") if signing_secret.nil?
  end

  before_create -> { self.kind ||= Kind::GENERIC.key }, if: -> { Source.exists? }
  before_save :replace_signing_secret, if: :signature_check_changed?
  after_update :recheck_refused_requests, if: -> { saved_change_to_signature_check? || saved_change_to_signing_secret? }

  # Of the newest events, the ones whose envelopes fit in RECENT_BYTES together, as the JSON that the
  # editor of a connection gets, where < > & take six bytes each. One that does not fit is skipped, and
  # a body that is too large on its own is not even loaded.
  def recent_events
    budget = RECENT_BYTES
    newest_events.where("octet_length(body) <= ?", RECENT_BYTES).find_each(order: :desc, batch_size: 10).select do |event|
      size = event.envelope.to_json.bytesize
      budget -= size if size <= budget
    end
  end

  def newest_events
    events.where(id: events.newest_first.limit(RECENT_EVENTS))
  end

  # What sends to the source, or nil until its first webhook says so.
  def sender
    Kind.find(kind)
  end

  # The kind whose signature the source checks, or nil.
  def checker
    Kind.find(signature_check)
  end

  # Takes the secret that the sender made. Nobody can read it back. The lock waits for a person who turns the check off.
  def paste_signing_secret(secret)
    with_lock("FOR NO KEY UPDATE") do
      assign_attributes(signing_secret: secret, signing_secret_made: false)
      save(context: :signing_secret)
    end
  end

  private
    def replace_signing_secret
      self.signing_secret_made = checker.present? && !checker.makes_secret?
      self.signing_secret = (SecureRandom.base58(32) if signing_secret_made)
    end
end
