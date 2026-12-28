class Delivery < ApplicationRecord
  GIVE_UP_AFTER = 3.days
  GAVE_UP = "postie gave up after #{GIVE_UP_AFTER.inspect}."

  belongs_to :event
  belongs_to :connection
  belongs_to :destination, optional: true # of its last try, or the one that it was made for
  has_many :attempts, -> { order(:id) }, inverse_of: :delivery
  delegate :project, to: :connection, allow_nil: true

  # One that failed waits for a person, who sends it again or dismisses it: nobody needs it any more.
  enum :status, %w[ pending delivered skipped failed dismissed ].index_by(&:itself)

  include Claim, Wired, Again

  before_create -> { self.destination_id ||= connection.destination_id }
  after_update_commit -> { LostField.learn_from(self) }, if: -> { saved_change_to_status? && fields_found? }

  attribute :next_attempt_at, default: -> { Time.current }
  attribute :give_up_at, default: -> { GIVE_UP_AFTER.from_now }

  scope :large, -> { joins(:event).where("octet_length(events.body) > ?", Transform::LARGE_EVENT) }
  scope :due, -> { pending.where(next_attempt_at: ..Time.current) }

  # A person sees these, and only these change with what they press. With IN in place of NOT IN, SQLite would read all
  # deliveries of each connection.
  scope :staying, -> { where.not(connection: Connection.where.not(id: Connection.staying)) }

  # A paused connection keeps its deliveries pending. They are in no line, and postie does not give up on them.
  scope :waiting, -> { pending.where.not(connection: Connection.stopped) }

  class << self
    # Every minute, for jobs that were lost, as when postie was killed.
    def recover
      Cause.recover
      Destination.whose_turn_it_is.find_each(&:deliver_later)
    end

    # One that is on its way right now is left to its answer.
    def make_due(deliveries, **changes)
      deliveries.pending.unclaimed.update_all(next_attempt_at: Time.current, **changes)
    end
  end

  # Where its connection leads now, and so its next try. What waits goes along when somebody moves the connection, and
  # so does what a person sends again.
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

  def moved?
    destination_id != connection.destination_id
  end

  def large?
    Transform.large?(event_bytes)
  end

  # Told without loading the body. An event that expired a moment ago has none.
  def event_bytes
    @event_bytes ||= Event.where(id: event_id).pick(Arel.sql("octet_length(body)")).to_i
  end

  # Why it waits while it is pending: its connection is :paused, its destination is :throttled or :down, or it waits
  # for its next :retry, or for its :turn in the line of its destination. Nil when it is on its way, or waits for a
  # place.
  def wait
    return unless pending?

    hold = connection.hold

    if hold.in?(%i[ paused throttled down ])
      hold
    elsif next_attempt_at.future?
      :retry
    elsif target.next_turn_at?
      :turn
    end
  end

  # Whether what came back is why it did not arrive. After an answer, its transform can still make no message.
  def stopped_by_answer?
    last_attempt.present? && last_error.in?([ nil, GAVE_UP ])
  end

  def complaint
    answer = attempts.last if stopped_by_answer?

    if answer
      answer.destination.complaint(answer)
    else
      last_error
    end
  end

  def due_deliveries_before_this_one
    Delivery.waiting.due.where(connection: target.connections, id: ...id)
  end

  # Sends the message, and writes down what came of it. Gives nil when there was no message to send.
  def deliver
    in_claim { run }
  rescue
    put_off
    raise
  end

  private
    def run
      result = transformed
      result.is_a?(Transform::Sent) ? post(result) : finish { end_with(result) }
    end

    def transformed
      Transform.too_large(event_bytes) || transform_event
    end

    def transform_event
      result = Transform.run_event(connection.transform, event, target.kind)
      self.fields_found = result.found if event.from_sender?
      result
    end

    # There is no message.
    def end_with(result)
      case result
      when Transform::Skipped
        end_as :skipped, skip_reason: result.reason
      when Transform::TooLarge
        fail_for :large, result.message
      when Transform::Failed
        fail_for result.out_of_memory? ? :memory : :message, result.message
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
      target.hear(self, outcome, sent_at)
      outcome
    end

    # Gives the outcome, when the request went out, and how many milliseconds it took.
    def send_out(sent)
      message = Destination::Message.new(id: message_id, payload: sent.payload, event:)
      sent_at = Time.current
      started = milliseconds_on_the_clock
      outcome = target.deliver(message)

      [ outcome, sent_at, milliseconds_on_the_clock - started ]
    end

    # After a backup is restored, the numbers of deliveries come again. An endpoint drops an ID that it knows.
    def message_id
      "postie-#{id}-#{created_at.to_i}"
    end

    def milliseconds_on_the_clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
    end

    def keep(outcome)
      if outcome.delivered?
        update!(status: :delivered, delivered_at: Time.current, last_error: nil)
      elsif outcome.rejected?
        fail_for target.down? ? :outage : target.fault_in(outcome.exchange)
      else
        try_again_at Time.current + (outcome.wait || backoff)
      end
    end

    # Giving up follows a try and never takes its place. So what waited while postie did not run has one, however late.
    def try_again_at(time)
      if time > give_up_at
        fail_for :outage, GAVE_UP
      else
        update!(next_attempt_at: time, last_error: nil)
        target.deliver_later(time)
      end
    end

    # After a fault of postie, which was a try too. The message can have arrived before the fault.
    def put_off
      if pending? && give_up_at.past?
        fail_for :outage, GAVE_UP
      else
        update_columns(next_attempt_at: Time.current + backoff)
        target.deliver_later(next_attempt_at)
      end
    end

    # With the reason, a person sees on the wire what to repair, and then sends all that failed for it again.
    def fail_for(reason, error = nil)
      place = reason.in?(%i[ message memory large ]) ? connection : target
      self.cause = Cause.behind(reason, place)
      end_as :failed, last_error: error
    end

    def end_as(status, last_error: nil, skip_reason: nil)
      self.destination = target
      update!(status:, last_error:, skip_reason:)
      nil
    end

    # In a savepoint, because a refused row would otherwise roll back the delivery, and postie would send the message
    # again.
    def record(outcome, sent_at, duration)
      transaction(requires_new: true) do
        self.destination = target
        attempts.create!(sent_at:, duration:, **outcome.exchange.to_h)
        delete_old_attempts
      end
    rescue => error
      logger.error "The attempt of delivery #{id} was not kept: #{error.class}"
    end

    # The last one without an answer stays, because the message can have arrived in it.
    def delete_old_attempts
      newest = attempts.reorder(id: :desc).limit(Attempt::KEPT).ids
      last_lost = attempts.where(answer_lost: true).maximum(:id)

      attempts.where.not(id: [ *newest, last_lost ]).delete_all
    end

    # A minute first, then as long as it waited so far, up to 30 minutes.
    def backoff
      waits_since = give_up_at - GIVE_UP_AFTER
      (Time.current - waits_since).seconds.clamp(1.minute, 30.minutes)
    end
end
