class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.days
  LOST_AFTER = 5.minutes
  GAVE_UP = "postie gave up after #{GIVE_UP_AFTER.inspect}."
  BUNDLED = 200 # deliveries in one message, at most. Each can need a process for its transform, all within one turn.
  LARGE_TURN = 0x706f7374 # the lock that a large event holds while it is delivered, see LargeDeliveryJob

  belongs_to :event
  belongs_to :connection
  belongs_to :destination, optional: true # of its last try, or the one that it was made for
  has_many :attempts, -> { order(:id) }, inverse_of: :delivery

  # One that failed waits for a person, who sends it again or dismisses it: nobody needs it any more.
  enum :status, %w[ pending delivered skipped failed dismissed ].index_by(&:itself)

  include Wired, Again

  before_create -> { self.destination_id ||= connection.destination_id }

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  # A paused connection keeps its deliveries pending. They are in no line, and postie does not give up on them.
  scope :waiting, -> { pending.where.not(connection: Connection.paused) }

  class << self
    def recover
      Cause.recover
      Destination.where(next_turn_at: ..Time.current).ids.each { LineJob.perform_later(it) }

      waiting.where(next_attempt_at: ...LOST_AFTER.ago).joins(connection: :destination).where(destinations: { next_turn_at: nil })
        .find_each { DeliveryJob.for(it.event_bytes).perform_later(it.id) }
    end

    # One that is on its way right now is left to its answer.
    def make_due(deliveries, **changes)
      where(id: deliveries.pending.lock("FOR UPDATE SKIP LOCKED").select(:id)).update_all(next_attempt_at: Time.current, **changes)
    end
  end

  # Where its connection leads now, and so its next try: what waits goes along when somebody moves the connection, and so does
  # what a person sends again.
  def target
    connection.destination
  end

  # Where it went, also when its connection leads elsewhere by now, or when that place is deleted.
  def destination
    super || Destination.gone(destination_id)
  end

  # What a page calls it: where it went, or where it goes while it waits.
  def place
    pending? ? target : destination
  end

  # Whether its next try goes to another place than the last.
  def moved?
    destination_id != connection.destination_id
  end

  # The bytes of the body of the event, told without loading it. None are left when the event expired a moment ago.
  def event_bytes
    @event_bytes ||= Event.where(id: event_id).pick(Arel.sql("octet_length(body)")).to_i
  end

  # Why it waits while it is pending: its connection is :paused, its destination is :throttled or :down, or it waits for
  # the rest of its :burst, for its next :retry, or for its :turn in the line of its destination. Nil when it is on its way.
  def wait
    return unless pending?

    if (hold = connection.hold).in?(%i[ paused throttled down ]) then hold
    elsif next_attempt_at.future? then bundle_at&.future? ? :burst : :retry
    elsif target.next_turn_at? then :turn
    end
  end

  # How many due deliveries the destination gets before this one, in its line.
  def ahead
    before_in_line.count
  end

  # How many others went out in the same message. They were delivered at the same moment.
  def others_in_message
    bundle_at && delivered? ? connection.deliveries.where(delivered_at:, bundle_at:).count - 1 : 0
  end

  # Sends it now, or lets it wait for its turn. Only the first of a bundle has a job, so it brings the others along.
  def deliver_or_line_up
    if lines_up?
      target.line_up(next_attempt_at)
    else
      outcome, sent_at = deliver
      target.hear(self, outcome, sent_at) if outcome
    end
  end

  def lines_up?
    target.line? || connection.bundles? || bundle_at?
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
    def before_in_line
      Delivery.waiting.due.where(connection: target.connections, id: ...id)
    end

    def run
      return fail_for(:outage, GAVE_UP) if give_up_at.past?
      return run_bundle if bundle_at && connection.bundles?

      sent = settle(transformed) or return
      (time = connection.next_bundle_at) ? wait_for_bundle(time) : post(sent)
    end

    def transformed(**)
      Transform.too_large(event_bytes) || begin
        take_large_turn if Transform.large?(event_bytes)
        Transform.run_events(connection.transform, [ event ], target.kind, **).sole
      end
    end

    # What there is to send. Any other result of the transform ends the delivery.
    def settle(result)
      case result
      in Transform::Sent then result
      in Transform::Skipped(reason:) then end_as :skipped, skip_reason: reason
      in Transform::TooLarge(message:) then fail_for :large, message
      in Transform::Failed(message:) then fail_for :message, message
      end
    end

    # Sends one message for these deliveries. Each keeps the try and the answer as its own, and the time of this one as
    # its bundle_at, so an event that comes later joins another bundle, and this one can go again as it was.
    def post(sent, deliveries = [ self ])
      outcome, sent_at = send_out(sent, deliveries)
      answered_at = Time.current
      again_at = answered_at + (outcome.wait || backoff) if outcome.is_a?(Destination::Retry)

      deliveries.each do |delivery|
        delivery.bundle_at = (sent_at if deliveries.many?)
        delivery.keep(outcome, answered_at:, again_at:)
      end
      deliveries.find(&:pending?)&.then { DeliveryJob.for(it.event_bytes).set(wait_until: again_at).perform_later(it.id) }
      [ outcome, sent_at ]
    rescue Destination::Unsendable => error
      deliveries.each { it.fail_for error.is_a?(Destination::Unready) ? :setup : :message, error.message }
      nil
    end

    # The request itself, which each delivery keeps as a try of its own. Gives the outcome and when it went out.
    def send_out(sent, deliveries = [ self ])
      message = Destination::Message.new(id: message_id(deliveries), payload: sent.payload, event:)
      sent_at = Time.current
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      outcome = Conversation.join(connection, sent.thread) { |conversation| Deadline.within { target.deliver(message.with(conversation:)) } }
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started

      deliveries.each do |delivery|
        delivery.went_to target
        delivery.record(sent_at:, duration:, **outcome.exchange.to_h)
      end
      [ outcome, sent_at ]
    end

    # Its tries until now keep the place that they went to.
    def went_to(place)
      return if destination_id == place.id

      attempts.where(destination_id: nil).update_all(destination_id:)
      self.destination = place
    end

    def keep(outcome, answered_at:, again_at:)
      case outcome
      in Destination::Delivered then update!(status: :delivered, delivered_at: answered_at, last_error: nil)
      in Destination::Rejected(exchange:) then fail_for target.down? ? :outage : target.fault_in(exchange)
      in Destination::Retry then again_at > give_up_at ? fail_for(:outage, GAVE_UP) : update!(next_attempt_at: again_at, last_error: nil)
      end
    end

    # With the reason, a person sees on the wire what to repair, and then sends all that failed for it again.
    def fail_for(reason, error = nil)
      self.cause = Cause.behind(reason, reason.in?(%i[ message large ]) ? connection : target)
      end_as :failed, last_error: error
    end

    def end_as(status, last_error: nil, skip_reason: nil)
      went_to target
      update!(status:, last_error:, skip_reason:)
      nil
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

  private
    # A large event waits until no other is delivered, also in the line of another destination, whose job cannot know
    # before its turn whether its event is large. The lock ends with the transaction of the delivery, whatever happens.
    def take_large_turn
      self.class.lease_connection.execute("SELECT pg_advisory_xact_lock(#{LARGE_TURN})")
    end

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
      Transform::Sent.new(payload: Transform.bundle(all_sent.map(&:line), target.kind, source: event.source.name, seconds: deliveries.last.created_at - deliveries.first.created_at))
    end

    # A minute first, then as long as it waited so far, up to 30 minutes.
    def backoff
      (Time.current - (give_up_at - GIVE_UP_AFTER)).seconds.clamp(1.minute, 30.minutes)
    end
end
