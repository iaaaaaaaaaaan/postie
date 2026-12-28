class Event < ApplicationRecord
  include JsonBody, Repeat, Wired

  KEPT_FOR = Rails.configuration.x.event_retention

  belongs_to :source
  delegate :project, to: :source, allow_nil: true
  belongs_to :pasted_by, class_name: "User", optional: true
  has_many :deliveries

  before_create -> { self.sent_at = Time.current }, if: :goes_out?
  after_create -> { deliver_to takers }, if: :sent_at?

  scope :newest_first, -> { order(id: :desc) }
  scope :no_larger_than, ->(bytes) { where("octet_length(body) <= ?", bytes) }

  def self.fitting(bytes)
    no_larger_than(bytes).find_each(order: :desc, batch_size: 10).lazy.select do |event|
      size = event.envelope_json.bytesize if event.json?
      fits = size && size <= bytes
      bytes -= size if fits
      fits
    end
  end

  def self.expire
    where(created_at: ...KEPT_FOR.ago).delete_in_batches
  end

  def large?
    Transform.large?(body.bytesize)
  end

  def url
    Rails.application.routes.url_helpers.event_url(source.project_id, self)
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

  # A person presses for it. Returns how many connections took it.
  def release
    with_lock do
      if deliveries.staying.exists?
        0
      else
        sent = deliver_to source.staying_connections
        touch :sent_at if sent.positive?
        dismiss_failed_copies if repeat?
        sent
      end
    end
  end

  def from_sender?
    !sample? && pasted_by_id.nil?
  end

  # The headers tell, and what a person pasted has none.
  def sender
    pasted_kind = source.sender if pasted_by_id?
    pasted_kind || Source::Kind.of(self)
  end

  def envelope
    { body: JSON.parse(opened_body, allow_duplicate_key: true), **envelope_around_body }
  end

  def envelope_json
    %({"body":#{opened_body},#{envelope_around_body.to_json.delete_prefix("{")})
  end

  private
    def opened_body
      sender.opened(body)
    end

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

    def goes_out?
      !repeat? && takers.exists?
    end

    # Returns how many connections took it.
    def deliver_to(connections)
      connections.order(:id).each { |connection|
        deliveries.create!(connection:)
        DeliveryJob.perform_later(connection.destination_id)
      }.size
    end

    def takers
      if came_by_itself?
        source.connections.working.lock
      else
        source.staying_connections.lock
      end
    end

    # A person did not press for it, as for a sample, a paste, or a request that they let in.
    def came_by_itself?
      from_sender? && !let_in?
    end
end
