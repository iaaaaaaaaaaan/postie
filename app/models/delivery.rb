class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.days
  LOST_AFTER = 5.minutes
  GAVE_UP = "postie gave up after #{GIVE_UP_AFTER.inspect}."

  belongs_to :event
  belongs_to :connection
  belongs_to :destination, optional: true # of its last try, or the one that it was made for
  has_many :attempts, -> { order(:id) }, inverse_of: :delivery

  # One that failed waits for a person, who sends it again or dismisses it: nobody needs it any more.
  enum :status, %w[ pending delivered skipped failed dismissed ].index_by(&:itself)

  include Claim, Wired, Again

  before_create -> { self.destination_id ||= connection.destination_id }
  after_update_commit -> { LostField.learn_from(self) }, if: -> { saved_change_to_status? && fields_found? }

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  # A person sees these, and only these change with what they press. With IN in place of NOT IN, SQLite would read all
  # deliveries of each connection.
  scope :staying, -> { where.not(connection: Connection.where.not(id: Connection.staying)) }

  # A paused connection keeps its deliveries pending. They are in no line, and postie does not give up on them.
  scope :waiting, -> { pending.where.not(connection: Connection.stopped) }

  class << self
    def recover
      Cause.recover
      Destination.where(next_turn_at: ..Time.current).ids.each { LineJob.perform_later(it) }

      waiting.where(next_attempt_at: ...LOST_AFTER.ago).joins(connection: :destination).where(destinations: { next_turn_at: nil })
        .find_each { DeliveryJob.for(it.event_bytes).perform_later(it.id) }
    end

    # One that is on its way right now is left to its answer.
    def make_due(deliveries, **changes)
      deliveries.pending.unclaimed.update_all(next_attempt_at: Time.current, **changes)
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
  # its next :retry, or for its :turn in the line of its destination. Nil when it is on its way.
  def wait
    return unless pending?

    if (hold = connection.hold).in?(%i[ paused throttled down ]) then hold
    elsif next_attempt_at.future? then :retry
    elsif target.next_turn_at? then :turn
    end
  end

  # How many due deliveries the destination gets before this one, in its line.
  def ahead
    before_in_line.count
  end

  # Sends it now, or lets it wait for its turn.
  def deliver_or_line_up
    if target.line?
      target.line_up(next_attempt_at)
    else
      outcome, sent_at = deliver
      target.hear(self, outcome, sent_at) if outcome
    end
  end

  # Sends it, and gives the outcome and when it went out, or nil when there was no request. When another job sends it, or
  # just did, this one does nothing.
  def deliver
    in_large_turn do
      claim_from(Delivery.waiting.where(next_attempt_at:)) { run }
    end
  end

  # After a fault of postie.
  def put_off
    update_columns(next_attempt_at: Time.current + backoff)
  end

  private
    def run
      if give_up_at.past?
        finish { fail_for(:outage, GAVE_UP) }
      else
        result = transformed
        result.is_a?(Transform::Sent) ? post(result) : finish { end_with(result) }
      end
    end

    def before_in_line
      Delivery.waiting.due.where(connection: target.connections, id: ...id)
    end

    def transformed
      Transform.too_large(event_bytes) || begin
        result = Transform.run_event(connection.transform, event, target.kind)
        self.fields_found = result.found if event.from_sender?
        result
      end
    end

    # There is no message.
    def end_with(result)
      case result
      when Transform::Skipped
        end_as :skipped, skip_reason: result.reason
      when Transform::TooLarge
        fail_for :large, result.message
      when Transform::Failed
        fail_for :message, result.message
      else
        raise "postie cannot end a delivery with #{result.class}."
      end
    end

    def post(sent)
      outcome, sent_at, duration = send_out(sent)
      transaction do
        record(outcome, sent_at, duration)
        finish { keep outcome }
      end
      [ outcome, sent_at ]
    rescue Destination::Unready => error
      finish { fail_for :setup, error.message }
    end

    # The request itself. Gives the outcome, when it went out, and how many milliseconds it took.
    def send_out(sent)
      message = Destination::Message.new(id: "postie-#{id}", payload: sent.payload, event:)
      sent_at = Time.current
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      outcome = target.deliver(message)
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started

      [ outcome, sent_at, duration ]
    end

    # Its tries until now keep the place that they went to.
    def went_to(place)
      return if destination_id == place.id

      attempts.where(destination_id: nil).update_all(destination_id:)
      self.destination = place
    end

    def keep(outcome)
      case outcome
      in Destination::Delivered then update!(status: :delivered, delivered_at: Time.current, last_error: nil)
      in Destination::Rejected(exchange:) then fail_for target.down? ? :outage : target.fault_in(exchange)
      in Destination::Retry(wait:) then try_again_at Time.current + (wait || backoff)
      end
    end

    def try_again_at(time)
      return fail_for(:outage, GAVE_UP) if time > give_up_at

      update!(next_attempt_at: time, last_error: nil)
      DeliveryJob.for(event_bytes).set(wait_until: time).perform_later(id)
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
    def record(outcome, sent_at, duration)
      transaction(requires_new: true) do
        went_to target
        attempts.create!(sent_at:, duration:, **outcome.exchange.to_h)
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
