class Event < ApplicationRecord
  include JsonBody, Repeat, Wired

  KEPT_FOR = 90.days

  belongs_to :source
  belongs_to :pasted_by, class_name: "User", optional: true
  has_many :deliveries

  validate -> { errors.add(:body, "must be JSON in UTF-8") unless body_checked? || json? }

  after_create :deliver_later, unless: :repeat?

  scope :newest_first, -> { order(id: :desc) }

  def self.fitting(bytes, each: bytes)
    where("octet_length(body) <= ?", each).find_each(order: :desc, batch_size: 10).lazy.select do |event|
      size = event.envelope.to_json.bytesize if event.json?
      fits = size && size <= [ bytes, each ].min
      bytes -= size if fits
      fits
    end
  end

  # The batches are small, because a body can have 25 MiB and a webhook waits for each batch.
  def self.expire
    where(created_at: ...KEPT_FOR.ago).in_batches(of: 100).delete_all
  end

  def large?
    Transform.large?(body.bytesize)
  end

  def reading=(reading)
    self.read_as = reading.read_as
    self.body = reading.body
    @checked_body = reading.body
  end

  def url
    Rails.application.routes.url_helpers.event_url(self)
  end

  def let_in?
    refused_at?
  end

  def came_at
    refused_at || created_at
  end

  def sample?
    headers["user-agent"] == Source::Intake::SAMPLED_BY
  end

  # Returns how many connections took it.
  def send_late
    with_lock do
      if held_back? || deliveries.exists?
        0
      else
        sent = deliver_later
        touch if sent.positive?
        sent
      end
    end
  end

  def from_sender?
    !sample? && pasted_by_id.nil?
  end

  def envelope
    { body: payload, **envelope_around_body }
  end

  def envelope_json
    %({"body":#{body},#{envelope_around_body.to_json.delete_prefix("{")})
  end

  private
    def envelope_around_body
      {
        headers: headers.transform_keys(&:downcase),
        event: {
          id:,
          url:,
          received_at: came_at.utc.iso8601(3),
          kind: topic,
          what: what || "New event",
          link: link || url
        },
        source: { name: source.name }
      }
    end

    def body_checked?
      !@checked_body.nil? && body == @checked_body
    end

    # Returns how many connections took it.
    def deliver_later
      job = DeliveryJob.for(body.bytesize)
      connections = source.connections.lock

      connections.each { |connection| job.perform_later(deliveries.create!(connection:).id) }.size
    end
end
