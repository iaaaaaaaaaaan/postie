# A webhook that postie took. Its body is JSON, and raw_body is what came instead, when that was not JSON.
class Event < ApplicationRecord
  include JsonBody, Repeat

  belongs_to :source
  has_many :deliveries

  validate -> { errors.add(:body, "must be JSON in UTF-8") unless json? }

  after_create :deliver_later, unless: :repeat?
  after_create_commit -> { @stored_at = Time.current }

  scope :newest_first, -> { order(id: :desc) }
  scope :previews, -> { select(:id, :source_id, :created_at, "left(body, 200) AS preview").includes(:source) }

  # Of these events, newest first, the ones whose envelopes fit in so many bytes together, as the JSON that
  # the editor gets, where < > & take six bytes each. One that does not fit is skipped, and a body that is
  # too large on its own is not even loaded.
  def self.fitting(bytes)
    where("octet_length(body) <= ?", bytes).find_each(order: :desc, batch_size: 10).select do |event|
      size = event.envelope.to_json.bytesize
      bytes -= size if size <= bytes
    end
  end

  def url
    Rails.application.routes.url_helpers.event_url(self)
  end

  # Keeps when the sender got its answer, and when the event was safe in the database before that.
  def answered
    update_columns stored_at: @stored_at, answered_at: Time.current
  end

  def let_in?
    refused_at?
  end

  def received_at
    (refused_at || created_at).utc.iso8601(3)
  end

  # Who acted, by the logins that the sender gives them, or empty when it does not say. An unknown one is an empty text.
  # The webhook shows who sent it, and where it does not, the source is of a kind.
  def actors
    webhook = Webhook.new(headers:, body:)
    [ Source::Kind.of(webhook), source.sender ].compact.find(&:says_who_acted?)&.actors(webhook) || []
  end

  # What a transform reads. The editor gets the same JSON as the server.
  def envelope
    {
      body: payload,
      headers: headers.transform_keys(&:downcase),
      event: { id:, url:, received_at: },
      source: { name: source.name }
    }
  end

  private
    # Returns how many connections take it.
    def deliver_later
      source.connections.taking_events.lock("FOR KEY SHARE SKIP LOCKED").each { |connection|
        DeliveryJob.perform_later(deliveries.create!(connection:).id)
      }.size
    end
end
