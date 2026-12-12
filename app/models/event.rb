class Event < ApplicationRecord
  belongs_to :source
  has_many :deliveries

  validate :body_is_json

  after_create :deliver_later

  scope :newest_first, -> { order(id: :desc) }
  scope :previews, -> { select(:id, :source_id, :created_at, "left(body, 200) AS preview").includes(:source) }

  def url
    Rails.application.routes.url_helpers.event_url(self)
  end

  def payload(**options)
    JSON.parse(body, allow_duplicate_key: true, **options)
  end

  # What a transform reads. The editor gets the same JSON as the server.
  def envelope
    {
      body: payload,
      headers: headers.transform_keys(&:downcase),
      event: { id:, url:, received_at: created_at.utc.iso8601(3) },
      source: { name: source.name }
    }
  end

  private
    def deliver_later
      source.connections.lock("FOR KEY SHARE SKIP LOCKED").each do |connection|
        DeliveryJob.perform_later(deliveries.create!(connection:).id)
      end
    end

    def body_is_json
      body.valid_encoding? ? payload : errors.add(:body, "must be UTF-8")
    rescue JSON::ParserError
      errors.add(:body, "must be JSON")
    end
end
