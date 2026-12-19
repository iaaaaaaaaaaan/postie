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

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  # A connection that holds keeps its deliveries pending. They are in no line, and postie does not give up on them.
  scope :waiting, -> { pending.where.not(connection: Connection.holding) }

  class << self
    def recover
      Destination.where(next_turn_at: ..Time.current).ids.each { LineJob.perform_later(it) }
      Subscription.where(next_turn_at: ..Time.current).ids.each { SubscriptionLineJob.perform_later(it) }

      waiting.where(next_attempt_at: ...LOST_AFTER.ago).joins(connection: :destination).where(destinations: { next_turn_at: nil })
        .left_joins(connection: :subscription).where(subscriptions: { next_turn_at: nil })
        .find_each { DeliveryJob.perform_later(it.id) }
    end

    # One that is on its way right now is left to its answer.
    def make_due(deliveries, **changes)
      idle(deliveries).update_all(next_attempt_at: Time.current, **changes)
    end

    def end_all(deliveries, status, reason)
      idle(deliveries).update_all(status:, last_error: reason, updated_at: Time.current)
    end

    private
      def idle(deliveries)
        where(id: deliveries.pending.lock("FOR UPDATE SKIP LOCKED").select(:id))
      end
  end

  # Why it waits, when that is not for its own next_attempt_at. See Connection#hold.
  def hold
    connection.hold if pending?
  end

  # Sends it now, or lets it wait for its turn. Only the first of a bundle has a job, so it brings the others along.
  def deliver_or_line_up
    line = connection.line

    if line.line? || connection.bundles? || bundle_at
      line.line_up
    else
      outcome, sent_at = deliver
      line.hear(outcome, sent_at) if outcome
    end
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
      connection.deliveries.pending.where(bundle_at:).update_all(bundle_at: nil)
    else
      update_columns(next_attempt_at: Time.current + backoff)
    end
  end

  protected
    def run
      subscription = connection.subscription
      turned_away = subscription&.turns_away(event)
      return end_as(:skipped, turned_away) if turned_away
      return end_as(:failed, GAVE_UP) if give_up_at.past?
      return wait_for_room(subscription) if subscription&.fill_up
      return run_bundle if bundle_at && connection.bundles?

      sent = settle(Transform.run(connection.transform, event.envelope, destination.kind)) or return
      (time = connection.next_bundle_at) ? wait_for_bundle(time) : post(sent)
    end

    # What there is to send. Any other result of the transform ends the delivery.
    def settle(result)
      case result
      in Transform::Sent then result
      in Transform::Skipped then end_as :skipped
      in Transform::Failed(message:) then end_as :failed, message
      end
    end

    # Sends one message for these deliveries. Each keeps the try and the answer as its own.
    def post(sent, deliveries = [ self ])
      self.bundle_at = nil if deliveries.one?
      message = Destination::Message.new(id: "postie-#{id}", payload: sent.payload, event:, subscription: connection.subscription)
      sent_at = Time.current
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      outcome = Conversation.join(connection, sent.thread) { |conversation| destination.deliver(message.with(conversation:)) }
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started
      again_at = Time.current + (outcome.wait || backoff) if outcome.is_a?(Destination::Retry)

      deliveries.each { it.keep(outcome, again_at:, sent_at:, duration:) }
      deliveries.find(&:pending?)&.then { DeliveryJob.set(wait_until: again_at).perform_later(it.id) }
      [ outcome, sent_at ]
    rescue Destination::Unsendable => error
      deliveries.each { it.end_as :failed, error.message }
      nil
    end

    def keep(outcome, again_at:, **attempt)
      record(**attempt, **outcome.exchange.to_h)

      case outcome
      in Destination::Delivered then update!(status: :delivered, delivered_at: Time.current, last_error: nil)
      in Destination::Rejected then end_as :failed
      in Destination::Retry then again_at > give_up_at ? end_as(:failed, GAVE_UP) : update!(next_attempt_at: again_at, last_error: nil)
      end
    end

    def end_as(status, error = nil)
      update!(status:, last_error: error)
      nil
    end

  private
    # The agent had as many events as it takes in an hour. Nothing of its connection runs until then.
    def wait_for_room(subscription)
      DeliveryJob.set(wait_until: subscription.full_until).perform_later(id)
      nil
    end

    def wait_for_bundle(time)
      opens = connection.deliveries.pending.where(bundle_at: time).none?
      update!(bundle_at: time, next_attempt_at: time)
      DeliveryJob.set(wait_until: time).perform_later(id) if opens
      nil
    end

    # Every delivery that waits for the same moment goes in one message. Events can be large, so one at a time is in memory.
    def run_bundle
      bundle = connection.deliveries.pending.where(bundle_at:).order(:id).limit(BUNDLED).lock("FOR UPDATE SKIP LOCKED")
      going = bundle.filter_map do |delivery|
        sent = delivery.settle(Transform.run(connection.transform, delivery.event.envelope, destination.kind, line: true))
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
