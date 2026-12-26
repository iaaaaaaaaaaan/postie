# A webhook that postie took. Its body is JSON, and raw_body is what came instead, when that was not JSON.
class Event < ApplicationRecord
  include JsonBody, Repeat

  KEPT_FOR = 90.days

  belongs_to :source
  belongs_to :pasted_by, class_name: "User", optional: true # The person who pasted it, see Source::Intake#paste.
  has_many :deliveries

  validate -> { errors.add(:body, "must be JSON in UTF-8") unless read? || json? }

  after_create :deliver_later, unless: :repeat?
  after_create_commit -> { @stored_at = Time.current }
  include Wired # After the line above, so that its signal does not count as storing.

  scope :newest_first, -> { order(id: :desc) }

  # Of these events, newest first, the ones whose envelopes fit in so many bytes together, and in `each` alone, as the
  # JSON that the editor gets, where < > & take six bytes each. One that does not fit is skipped, and so is one from
  # before JSON had its limits. A body that is too large on its own is not even loaded. The
  # list is lazy, so whoever takes only the first event reads no others.
  def self.fitting(bytes, each: bytes)
    where("octet_length(body) <= ?", each).find_each(order: :desc, batch_size: 10).lazy.select do |event|
      next unless event.json?

      size = event.envelope.to_json.bytesize
      bytes -= size if size <= [ bytes, each ].min
    end
  end

  # Also one that never went out. Its deliveries go with it, and one that is on its way holds up its batch until the answer
  # is there. The batches are small because a body can have 25 MiB. What a message misses goes with the last event that had
  # it, since only that one shows what it was.
  def self.expire
    where(created_at: ...KEPT_FOR.ago).in_batches(of: 100).delete_all
    LostField.where.missing(:last_had).delete_all
  end

  # The body as a Webhook::Reading read it. The reading checked it already, and a second parse of a large body takes as
  # long as the first.
  def reading=(reading)
    self.read_as, self.body = reading.read_as, reading.body
    @read_body = reading.body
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

  # Whether postie made it itself, see Source::Intake#sample.
  def sample?
    headers["user-agent"] == Source::Intake::SAMPLED_BY
  end

  # Sends an event that has no delivery, because it came before its source had a connection or lost the one that it had. Not
  # one that is there already, or on its way. Keeps when, for the deliveries go with their connection. Returns how many
  # connections took it.
  def send_late
    with_lock { held_back? || deliveries.exists? ? 0 : deliver_later.tap { |sent| touch if sent.positive? } }
  end

  # What a transform reads. The editor gets the same JSON as the server.
  def envelope
    { body: payload, **envelope_around_body }
  end

  # The envelope as JSON, with the body as postie keeps it, which is JSON already. So the job that delivers a large event
  # holds its body as text, and only the process of its transform reads it, see Transform::Lazy.
  def envelope_json
    %({"body":#{body},#{envelope_around_body.to_json.delete_prefix("{")})
  end

  private
    def envelope_around_body
      {
        headers: headers.transform_keys(&:downcase),
        event: { id:, url:, received_at: (refused_at || created_at).utc.iso8601(3), kind: topic, what: what || "New event", link: link || url },
        source: { name: source.name }
      }
    end

    def read?
      !@read_body.nil? && body == @read_body
    end

    # Returns how many connections take it.
    def deliver_later
      job = DeliveryJob.for(body.bytesize)
      source.connections.lock("FOR KEY SHARE SKIP LOCKED").each { |connection|
        job.perform_later(deliveries.create!(connection:).id)
      }.size
    end
end
