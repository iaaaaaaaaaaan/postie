class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.days
  LOST_AFTER = 5.minutes
  GAVE_UP = "postie gave up after #{GIVE_UP_AFTER.inspect}."
  BUNDLED = 200 # deliveries in one message, at most. Each can need a process for its transform, all within one turn.

  belongs_to :event
  belongs_to :connection
  has_many :attempts, -> { order(:id) }, inverse_of: :delivery
  delegate :destination, to: :connection

  enum :status, %w[ pending delivered skipped failed ].index_by(&:itself)

  include Wired

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  # A paused connection keeps its deliveries pending. They are in no line, and postie does not give up on them.
  scope :waiting, -> { pending.where.not(connection: Connection.paused) }

  class << self
    def recover
      Destination.where(next_turn_at: ..Time.current).ids.each { LineJob.perform_later(it) }

      waiting.where(next_attempt_at: ...LOST_AFTER.ago).joins(connection: :destination).where(destinations: { next_turn_at: nil })
        .find_each { DeliveryJob.for(it.event_bytes).perform_later(it.id) }
    end

    # One that is on its way right now is left to its answer.
    def make_due(deliveries, **changes)
      where(id: deliveries.pending.lock("FOR UPDATE SKIP LOCKED").select(:id)).update_all(next_attempt_at: Time.current, **changes)
    end
  end

  # The bytes of the body of the event, told without loading it.
  def event_bytes
    @event_bytes ||= Event.where(id: event_id).pick(Arel.sql("octet_length(body)"))
  end

  # Why it waits, when that is not for its own next_attempt_at. See Connection#hold.
  def hold
    connection.hold if pending?
  end

  # How many due deliveries the destination gets before this one, in its line.
  def ahead
    Delivery.waiting.due.where(connection: destination.connections, id: ...id).count
  end

  # How many others went out in the same message. They were delivered at the same moment.
  def others_in_message
    bundle_at && delivered? ? connection.deliveries.where(delivered_at:, bundle_at:).count - 1 : 0
  end

  # Sends it now, or lets it wait for its turn. Only the first of a bundle has a job, so it brings the others along.
  def deliver_or_line_up
    if lines_up?
      destination.line_up(next_attempt_at)
    else
      outcome, sent_at = deliver
      destination.hear(self, outcome, sent_at) if outcome
    end
  end

  def lines_up?
    destination.line? || connection.bundles? || bundle_at?
  end

  # Sends it, and gives the outcome and when it went out, or nil when there was no request. The lock on its row
  # lasts until the answer is kept. So when another job sends it, or just did, this one does nothing.
  def deliver
    transaction { Delivery.waiting.lock("FOR UPDATE SKIP LOCKED").find_by(id:, next_attempt_at:)&.run }
  end

  # After a fault of postie. A burst comes apart, since one of its events can be the reason: each goes by itself again,
  # and what is still too much for that makes a new burst.
  def put_off
    if bundle_at
      Delivery.pending.where(connection_id:, bundle_at:).update_all(bundle_at: nil)
    else
      update_columns(next_attempt_at: Time.current + backoff)
    end
  end

  protected
    def run
      return end_as(:failed, GAVE_UP) if give_up_at.past?
      return run_bundle if bundle_at && connection.bundles?

      sent = settle(transformed) or return
      (time = connection.next_bundle_at) ? wait_for_bundle(time) : post(sent)
    end

    def transformed(**)
      Transform.too_large(event_bytes) ||
        Transform.run(connection.transform, event.envelope.to_json, destination.kind, large: Transform.large?(event_bytes), **)
    end

    # What there is to send. Any other result of the transform ends the delivery.
    def settle(result)
      case result
      in Transform::Sent then result
      in Transform::Skipped then end_as :skipped
      in Transform::Failed(message:) then end_as :failed, message
      end
    end

    # Sends one message for these deliveries. Each keeps the try and the answer as its own, and the time of this one as
    # its bundle_at, so an event that comes later joins another bundle, and this one can go again as it was.
    def post(sent, deliveries = [ self ])
      message = Destination::Message.new(id: message_id(deliveries), payload: sent.payload, event:)
      sent_at = Time.current
      deliveries.each { it.bundle_at = (sent_at if deliveries.many?) }
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      outcome = Conversation.join(connection, sent.thread) { |conversation| Deadline.within { destination.deliver(message.with(conversation:)) } }
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started
      answered_at = Time.current
      again_at = answered_at + (outcome.wait || backoff) if outcome.is_a?(Destination::Retry)

      deliveries.each { it.keep(outcome, answered_at:, again_at:, sent_at:, duration:) }
      deliveries.find(&:pending?)&.then { DeliveryJob.for(it.event_bytes).set(wait_until: again_at).perform_later(it.id) }
      [ outcome, sent_at ]
    rescue Destination::Unsendable => error
      deliveries.each { it.end_as :failed, error.message }
      nil
    end

    def keep(outcome, answered_at:, again_at:, **attempt)
      record(**attempt, **outcome.exchange.to_h)

      case outcome
      in Destination::Delivered then update!(status: :delivered, delivered_at: answered_at, last_error: nil)
      in Destination::Rejected then end_as :failed
      in Destination::Retry then again_at > give_up_at ? end_as(:failed, GAVE_UP) : update!(next_attempt_at: again_at, last_error: nil)
      end
    end

    def end_as(status, error = nil)
      update!(status:, last_error: error)
      nil
    end

  private
    # The other side can take an ID that it knows for a repeat, also after a try that postie got no answer to. So other
    # deliveries in a message mean another ID.
    def message_id(deliveries)
      ids = deliveries.map(&:id)

      "postie-#{ids.one? ? ids.sole : "bundle-#{Digest::SHA256.hexdigest(ids.join(" ")).first(32)}"}"
    end

    def wait_for_bundle(time)
      opens = connection.deliveries.pending.where(bundle_at: time).none?
      update!(bundle_at: time, next_attempt_at: time)
      DeliveryJob.for(event_bytes).set(wait_until: time).perform_later(id) if opens
      nil
    end

    # Every delivery that waits for the same moment goes in one message. Events can be large, so one at a time is in memory.
    def run_bundle
      bundle = connection.deliveries.pending.where(bundle_at:).order(:id).limit(BUNDLED).lock("FOR UPDATE SKIP LOCKED")
      going = bundle.filter_map do |delivery|
        sent = delivery.settle(delivery.transformed(line: true))
        delivery.association(:event).reset
        [ delivery, sent ] if sent
      end
      return if going.empty?

      deliveries, all_sent = going.transpose
      deliveries.first.post(deliveries.one? ? all_sent.first : one_for_all(all_sent, deliveries), deliveries)
    end

    # Its events can belong to many threads, so it joins none. The next message of each goes on as if it had not been.
    def one_for_all(all_sent, deliveries)
      Transform::Sent.new(payload: Transform.bundle(all_sent.map(&:line), destination.kind, source: event.source.name, seconds: deliveries.last.created_at - deliveries.first.created_at))
    end

    # In a savepoint, because a refused row would otherwise roll back the delivery, and postie would send the message again.
    def record(**attempt)
      transaction(requires_new: true) do
        attempts.create!(attempt)
        attempts.reorder(id: :desc).offset(Attempt::KEPT).delete_all
      end
    rescue => error
      logger.error "The attempt of delivery #{id} was not kept: #{error.class}"
    end

    # A minute first, then as long as it waited so far, up to 30 minutes.
    def backoff
      (Time.current - (give_up_at - GIVE_UP_AFTER)).seconds.clamp(1.minute, 30.minutes)
    end
end
