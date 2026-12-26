class Source < ApplicationRecord
  include Checks, Deletable, Examples, Intake, Nameable, Recorded, Rotation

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

  normalizes :kind, :signature_check, with: ->(key) { key.presence }
  normalizes :signing_secret, with: ->(secret) { secret.strip.presence }

  validates :kind, inclusion: { in: Kind::ALL.map(&:key), allow_nil: true }
  validates :signature_check, inclusion: { in: Kind.signing.map(&:key), allow_nil: true }
  validate on: :signing_secret do
    if checker.nil? then errors.add(:base, "Turn on a signature check first.")
    elsif signing_secret.nil? then errors.add(:base, "Paste the secret first.")
    elsif flaw = checker.signature.flaw_in_secret(signing_secret) then errors.add(:base, flaw)
    end
  end

  before_create -> { self.kind ||= Kind::GENERIC.key }, if: -> { Source.exists? }
  before_save :renew_signing_secret, if: -> { signature_check_changed? || kind_changed? }
  after_destroy_commit -> { Cause.settle } # its deliveries are gone
  after_update :recheck_refused_requests, if: :saved_change_to_signing_secret?

  def goes_along
    connections.includes(:source, :destination)
  end

  # The log knows of a secret once the check needs it. One that waits is no change, and an undo has nothing to bring back.
  def setup_values
    { **super, "signing_secret" => (signing_secret if checker) }
  end

  def why_not_back(name, side)
    "Its next webhook would say again what sends to it." if name == "kind" && side.value.nil?
  end

  # From when until when each connection was there that had been at this source and is deleted. The deliveries of its events went
  # with it, and only the change log still knows, also of one that somebody moved to another source before. One that is older than
  # the log has no beginning.
  def lost_connections
    Source.find_lost_connections [ self ] unless defined? @lost_connections
    @lost_connections
  end

  # Reads that for all of these at once.
  def self.find_lost_connections(sources)
    return if sources.empty?

    places = sources.map(&:change_place).uniq
    known = Change.at_each(places).where(subject_type: "Connection").distinct.pluck("place", :subject_id).group_by(&:first).transform_values { |rows| rows.map { "connection:#{it.last}" } }
    lost = Change.gone.at_each(places + known.values.flatten).distinct.pluck(:places, :updated_at)
      .flat_map { |places, at| places.grep(/\Aconnection:/).map { [ it, places, at ] } }
    made = Change.created.at_each(lost.map(&:first)).pluck("place", :created_at).to_h

    # A destination takes the connections of all its sources along. Where the log knows one of them, it knows its source.
    sources.each do |source|
      here = lost.select { |connection, places, _| known[source.change_place]&.include?(connection) || (made[connection].nil? && places.include?(source.change_place)) }
      source.lost_connections = here.map { |connection, _, at| made[connection]..at }
    end
  end

  attr_writer :lost_connections

  # What sends to the source, or nil until its first webhook says so.
  def sender
    Kind.find(kind)
  end

  # The name, unless postie gave it: that of a first source, or that of its sender.
  def given_name
    name unless name.in?([ FIRST_NAME, sender&.title ])
  end

  # Another sender, or nil for whatever the first webhook says, because a person picked the wrong one. That is only for a
  # source without an event, and the lock makes a first webhook wait. The URL stays, and so does a name that the person
  # gave. The check of another sender goes, because it would refuse every webhook of this one.
  def change_sender(kind)
    with_lock do
      next false if events.exists?

      update!(kind:, name: given_name || Kind.find(kind)&.title || FIRST_NAME, signature_check: (signature_check if signature_check == kind))
    end
  end

  # The kind whose signature the source checks, or nil.
  def checker
    Kind.find(signature_check)
  end

  # The kind that the signing secret is for. Without a checker, it waits for the first webhook that is signed with the secret,
  # see Source::Intake#start_check.
  def signer
    checker || (sender if signing_secret)
  end

  private
    def words_for(name, value)
      case name
      when "kind" then Kind.find(value)&.title || super
      when "signature_check" then Kind.find(value)&.check || super
      else super
      end
    end

    # Another check has another secret, and no old one. A sender whose form asks for a secret gets one before the check is on, and
    # the check starts with that one. A person who turns the check off wants none.
    def renew_signing_secret
      before = Kind.find(signature_check_was) || (Kind.find(kind_was) if signing_secret_was)
      now = checker || (sender if sender&.form && kind_changed?)
      return if now == before

      self.signing_secret_made = now.present?
      self.signing_secret = now&.signature&.new_secret
      retired_credentials.secrets.each(&:destroy!)
    end
end
