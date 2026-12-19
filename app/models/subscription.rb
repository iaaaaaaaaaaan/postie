# What an AI agent asked for at /mcp: the events of one source, at an address of its own. Nothing goes there before a
# person approves it. All the rest is its connection, like any other: the transform, the deliveries and the holds.
class Subscription < ApplicationRecord
  include Destination::Line

  EVENT = "webhook.received" # the one kind of event that postie has for an agent, with the source as its argument
  PER_HOUR = [ 10, 20, 60, 120, 600 ]
  MAX_URL = 2048
  SECRET_BYTES = 24..64
  SECRETS_OVERLAP = 10.minutes # in which both secrets sign, after an agent brings a new one

  belongs_to :connection
  belongs_to :decided_by, class_name: "User", optional: true
  delegate :source, :destination, :deliveries, to: :connection
  delegate :status_line, to: :destination, private: true

  encrypts :url, :secret, :previous_secret

  enum :decision, %w[ waiting approved refused ].index_by(&:itself)

  scope :ended, -> { where(ends_at: ..Time.current) }
  scope :closed, -> { refused.or(ended) }
  scope :holding, -> { waiting.or(where.not(full_until: ..Time.current)) }

  # After a new secret, what waits need not wait any longer.
  after_update_commit :try_now, if: :saved_change_to_secret?

  validate :url_can_be_called
  validate :secret_can_sign
  validates :per_hour, inclusion: { in: PER_HOUR }

  class << self
    # The same agent, source and URL are the same subscription, also after it ended.
    def uid_of(agent, source, url)
      "sub_#{Digest::SHA256.hexdigest([ agent.id, url, EVENT, { source: source.id.to_s } ].to_json).first(32)}"
    end

    def clear_ended
      ended.waiting.or(ended.where(connection_id: Delivery.pending.select(:connection_id))).find_each(&:clear_away)
    end
  end

  def ended?
    ends_at.present? && ends_at.past?
  end

  def closed?
    refused? || ended?
  end

  # One event at a time, oldest first, so that no two take the last place of an hour.
  def line? = true

  # The URL without what can be a secret in it, which is every value of its query.
  def address
    base, query = url.split("?", 2)
    parts = query&.split("&")&.map { |part| part.include?("=") ? "#{part[/\A[^=]*/]}=#{Destination::OverHttp::MASK}" : Destination::OverHttp::MASK }

    [ base, parts&.join("&") ].compact.join("?")
  end

  def secrets
    [ secret, (previous_secret if secret_replaced_at&.after?(SECRETS_OVERLAP.ago)) ].compact
  end

  # Why its deliveries wait, like Connection#hold.
  def hold
    if waiting? then :approval
    elsif full_until&.future? then :full
    end
  end

  # How its deliveries fare. Why one fails is a word of the protocol and nothing of the answer, or an agent could read
  # with it what is at a URL.
  def delivery_status
    last_try = Attempt.where(delivery: deliveries.pending).order(:id).last
    held = connection.hold

    { last_delivery_at: deliveries.maximum(:delivered_at), last_error: (reason_of(last_try) if last_try), held: (true if held && held != :down), held_for: (full_until - Time.current if held == :full) }
  end

  # Why this event does not go to the agent, or nil.
  def turns_away(event)
    if closed?
      why_closed
    elsif (name = destination.own_name_in(event))
      "#{name} caused this event, and that is #{destination.name} itself. postie never sends an agent its own doing."
    end
  end

  # What waited goes out, oldest first, and has its 3 days from now. Returns how many, or false.
  def approve(user)
    in_turn do
      next false unless waiting? && !ended?

      decide :approved, user
      Delivery.make_due(deliveries, give_up_at: Delivery::GIVE_UP_AFTER.from_now).tap { line_up }
    end
  end

  # For one that waits, and for one that a person approved before. The agent cannot subscribe to the same again.
  def refuse(user)
    in_turn do
      next false if closed?

      decide :refused, user
      turn_away_what_waits
      SubscriptionRefusedJob.perform_later(id)
      true
    end
  end

  # With a new secret, the old one goes on for a moment, because of what is on its way.
  def renew(secret:, ends_at:)
    self.previous_secret, self.secret_replaced_at = self.secret, Time.current if persisted? && secret != self.secret
    self.secret, self.ends_at = secret, ends_at
    connection.save! if new_record?
    save!
  end

  def unsubscribe
    in_turn do
      update!(ends_at: Time.current)
      clear_away
    end
  end

  # One that nobody approved leaves nothing behind. Any other stays, with what went to it, until a person deletes it.
  def clear_away
    in_turn do
      next unless ended?

      waiting? ? connection.destroy! : turn_away_what_waits
    end
  end

  def change_cap(per_hour)
    in_turn do
      update(per_hour:, full_until: nil).tap { |changed| line_up if changed }
    end
  end

  # When the last hour had as many as it may, its deliveries wait until the first of them is an hour old. postie gives up
  # on none because of that. Returns that time, or nil while there is room.
  def fill_up
    first = deliveries.where.not(delivered_at: ..1.hour.ago).order(delivered_at: :desc).offset(per_hour - 1).pick(:delivered_at) or return

    update_columns(full_until: first + 1.hour)
    Delivery.make_due(deliveries.where(give_up_at: ...(full_until + Delivery::GIVE_UP_AFTER / 2)), give_up_at: full_until + Delivery::GIVE_UP_AFTER)
    full_until
  end

  private
    def connections = Connection.where(id: connection_id)
    def line_job = SubscriptionLineJob

    # The lock of the agent, so that all its subscriptions change one after the other.
    def in_turn
      destination.with_lock(Destination::LOCK) do
        reload
        yield
      end
    end

    def decide(decision, user)
      update!(decision:, decided_by: user, decided_at: Time.current)
    end

    # One that is on its way right now is left to its answer. Delivery asks turns_away before each try.
    def turn_away_what_waits
      Delivery.end_all(deliveries, :skipped, why_closed)
    end

    def reason_of(attempt)
      case attempt.response_code
      when 500.. then "http_5xx"
      when Integer then "http_4xx"
      else
        case attempt.error
        when /did not answer in time/ then "timeout"
        when /SSL|certificate/ then "tls_error"
        else "connection_refused"
        end
      end
    end

    def why_closed
      if refused?
        "#{decided_by&.email_address || "A person"} refused this subscription of #{destination.name}."
      else
        "The subscription of #{destination.name} ended before this event went out."
      end
    end

    # A program wrote this URL and no person, so it is https, and PublicAddress looks at its host before each request.
    def url_can_be_called
      uri = URI.parse(url.to_s)
      return if Destination::Agent.stand_in?(url)

      errors.add(:url, "must be an https:// URL with a host") unless uri.is_a?(URI::HTTPS) && uri.hostname.present?
      errors.add(:url, "must not have a user, a password or a part after #") if uri.userinfo || uri.fragment
      errors.add(:url, "must have at most #{MAX_URL} characters") if url.to_s.length > MAX_URL
    rescue URI::Error
      errors.add(:url, "is not a URL that a request can use")
    end

    def secret_can_sign
      key = secret.to_s[/\Awhsec_(.+)\z/m, 1]&.unpack1("m0")
      errors.add(:secret, "must be whsec_ and the base64 of 24 to 64 random bytes") unless key && SECRET_BYTES.cover?(key.bytesize)
    rescue ArgumentError
      errors.add(:secret, "must be whsec_ and the base64 of 24 to 64 random bytes")
    end
end
