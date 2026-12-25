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
  after_destroy_commit -> { Cause.settle } # its deliveries are gone
  after_update :recheck_refused_requests, if: -> { saved_change_to_signature_check? || saved_change_to_signing_secret? }

  def goes_along
    connections.includes(:source, :destination)
  end

  # A watch is a part of its source, and a watched source takes no webhooks at a URL of its own.
  def setup_values
    return super unless kind == Kind::WATCHED.key

    { **super.except("token"), **watch&.setup_values.to_h.transform_keys { "watch.#{it}" } }
  end

  def side_of(name, value)
    name.start_with?("watch.") ? watch_as_it_was.side_of(name.delete_prefix("watch."), value) : super
  end

  def label_for(name)
    name.start_with?("watch.") ? watch_as_it_was.label_for(name.delete_prefix("watch.")) : super
  end

  # Also the name goes through the watch then, as it does on the page.
  def put_back(values)
    watched = values.select { |name, _| name.start_with?("watch.") }
    return super if watched.empty?

    changed = reload_watch # The lock reads this source again, and that forgets its watch.
    changed.change(values.transform_keys { it.delete_prefix("watch.") }).tap { errors.merge!(changed.errors) unless it }
  end

  # The address of its watch leads here too.
  def change_places
    [ change_place, ("watch:#{watch.id}" if watch&.id) ].compact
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

  # What gets in: :anything without a signature check, only what is :signed with a check that has its secret, as a sample
  # is, and :nothing before the check has a secret.
  def admits
    if checker.nil? then :anything
    elsif signing_secret then :signed
    else :nothing
    end
  end

  private
    # Gone with the source, when the log writes down what that was.
    def watch_as_it_was = watch || Watch.new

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
