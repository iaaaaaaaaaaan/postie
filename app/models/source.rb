class Source < ApplicationRecord
  include Checks, Deletable, Intake, Nameable, Recorded, Rotation

  RECENT_EVENTS = 50
  RECENT_BYTES = 2.megabytes

  # The name of a first source until its first webhook says what sends to it.
  FIRST_NAME = "Webhooks"

  TOKEN_LENGTH = 24

  has_secure_token length: TOKEN_LENGTH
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

  def goes_along
    connections.includes(:source, :destination)
  end

  # A watch is a part of its source, and a watched source takes no webhooks at a URL of its own. The token of a source that
  # gets mail is its address, which is in no list of records_changes either, so the log says only that it changed.
  def setup_values
    if kind == Kind::WATCHED.key
      { **super.except("token"), **watch&.setup_values.to_h.transform_keys { "watch.#{it}" } }
    elsif mail?
      super.transform_keys { it == "token" ? "address" : it }
    else
      super
    end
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

  # What sends to the source, or nil until its first webhook says so.
  def sender
    Kind.find(kind)
  end

  def mail?
    sender == Kind::MAIL
  end

  # Whoever mails a source knows its token, but gets no second way in: no webhook, and no paste.
  def takes_webhooks?
    !mail?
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
