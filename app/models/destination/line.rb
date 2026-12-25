# The line of a destination: its deliveries go one at a time, oldest first. It forms when the destination has a
# rate, and when it cannot take deliveries as they come. Any other delivery goes as soon as its job runs, next
# to others.
#
#   up          takes deliveries
#   throttled   asked postie to wait, until next_turn_at
#   down        answers "try again", so postie holds its deliveries and tries it every 5 minutes, until one gets through
#   catching_up takes deliveries again, and gets those that waited
#
# The line moves while next_turn_at is set. A turn sends one delivery, or the message of a check, and sets the time of the
# next one, and a LineJob comes for that. A job too many finds that its turn was taken. For a job that was lost,
# Delivery.recover makes another.
module Destination::Line
  extend ActiveSupport::Concern

  STREAK = 3 # times "try again" in a row, and the destination is down
  TRY_EVERY = 5.minutes
  CATCH_UP_RATE = 10 # a second, for a destination without a rate

  # A job comes this early for its turn, since the dispatcher needs about as long to give it out (config/queue.yml), and
  # waits for the rest. The worker takes it at its next look, up to a second later.
  SOON = 0.1.seconds

  # When the next turn is this close, the job stays for it. So a line of 2 or more a second keeps its pace, which a look of
  # the worker for each turn would take, and a line of one a second leaves the thread to others between its turns.
  STAY = 0.5.seconds

  # How long one job stays, at most. Then the line stands behind the other jobs again, so quick turns leave them a thread.
  SHIFT = 1.second

  # A turn that was due this long before the job of a delivery that asks for it lost its own job. The two wait in the same
  # queue, so the queue starts the job of the turn first, however far behind it is.
  LATE = 5.seconds

  # More than two tries take, each within Deadline::LIMIT. After it, the line goes on without the job that took the turn.
  # That job can still be there, with two slow tries while the destination is down, or with a mail, which has no such
  # limit. A delivery on its way keeps its lock, so none goes twice.
  TURN = Deadline::LIMIT * 2

  # How early a turn may be. A sleep can end a little early, and a turn that no job takes stops the line.
  EARLY = 0.005.seconds

  # FOR UPDATE would hold up a new connection to this destination.
  LOCK = "FOR NO KEY UPDATE"

  STEADY = { failures: 0, failing_since: nil, last_answer: nil }

  included do
    has_many :connections

    enum :health, %w[ up throttled down catching_up ].index_by(&:itself)

    after_update_commit :try_now, if: :saved_change_to_config?
  end

  # The most requests a second that this destination may get, or nil. A kind says what its platform allows.
  def rate = nil

  # How long its pace takes for that many messages, with a second for each in which a busy queue starts its job.
  def seconds_for(messages)
    rate ? messages * (gap + 1) : 0
  end

  def line?
    rate.present? || next_turn_at.present? || !up?
  end

  # Whether the first in its line goes out now, and does not wait for the pause after another. A turn that is taken is over later
  # than any such pause, see TURN.
  def turn_now?
    next_turn_at.nil? || next_turn_at <= Time.current || next_turn_at > gap.seconds.from_now
  end

  # Starts the line, unless it moves already. Its caller asks at the time when its own job was due.
  def line_up(asked_at = Time.current)
    change_line { next_turn Time.current if next_turn_at.nil? }
    come_for_next_turn if next_turn_at < asked_at - LATE
  end

  # The turn that a job came for, and those that follow it soon. When another job had that turn, this one is one too many:
  # with two for each turn of a line, it would never have one again, and each of them keeps a thread.
  def take_turns(turn = next_turn_at)
    over = SHIFT.from_now
    return if next_turn_at.nil? || next_turn_at != turn || next_turn_at > over

    loop do
      sleep [ next_turn_at - Time.current, 0 ].max
      take_turn or return
      break if @fault || next_turn_at > STAY.from_now || over.past?
    end
    come_for_next_turn
    raise @fault if @fault
  end

  # A check that a person started takes the next turn of the line, before what waits, so nothing goes out beside it. A
  # destination that is down has a turn only every 5 minutes, so the check brings it to now. A turn within TURN can be one on
  # its way, so it stays, and the check goes a gap after its answer, also when the destination is still down. Without a
  # line, the check goes now.
  def take_check(check)
    if down? then change_line { next_turn Time.current if next_turn_at.nil? || next_turn_at > TURN.from_now }
    elsif line? then line_up
    else CauseCheckJob.perform_later(check.id)
    end
  end

  # What the answer to a delivery outside of the line says about the destination.
  def hear(delivery, outcome, sent_at)
    change_line { learn(delivery, outcome, sent_at) }
  end

  private
    # What waits for this destination, without what waits for a paused connection.
    def waiting
      Delivery.waiting.where(connection: connections)
    end

    # Sends one delivery, or the message of a check. Returns nil when there was no turn to take, or the line ended.
    def take_turn
      turn = locked { start_turn } or return
      delivery, outcome, sent_at = turn.is_a?(Cause::Check) ? try_check(turn) : [ turn, *(down? ? try_out(turn) : try_one(turn)) ]

      locked do
        learn(delivery, outcome, sent_at) if outcome
        next_turn time_after(sent_at) unless outcome && (throttled? || (down? && Cause::Check.waiting_for(self).none?))
      end
      true
    end

    # The check or the delivery whose turn it is. Without one, the line ends.
    def start_turn
      return if next_turn_at.nil? || next_turn_at > EARLY.from_now

      turn = Cause::Check.waiting_for(self).first || (down? ? waiting : waiting.due).order(:id).lock("FOR UPDATE SKIP LOCKED").first
      steady = throttled? || (catching_up? && turn.nil?)
      update_columns(next_turn_at: (TURN.from_now if turn), health: steady ? "up" : health)
      turn
    end

    # A fault of postie ends the check, and the line goes on.
    def try_check(check)
      check.send_one
    rescue => @fault
      nil
    end

    # A message that the destination stumbles over says nothing about the others. So when the oldest does not get
    # through, the one that waits longest for a try goes too.
    def try_out(oldest)
      answer = try_one(oldest)
      return answer unless @fault || (answer in [ Destination::Retry(wait: nil) | Destination::Rejected, _ ])

      waiting.where.not(id: oldest.id).order(:next_attempt_at, :id).limit(20).lazy.filter_map { try_one(it) }.first || answer
    end

    # A delivery that postie itself fails on goes to the back, or the whole line would stop at it. The job fails
    # with that fault once the turn is over.
    def try_one(delivery)
      delivery.deliver
    rescue => @fault
      delivery.put_off
      nil
    end

    # A refusal shows that the destination works, but not while it is down. What answers then can be a proxy with
    # a 404, or the destination without its old token, and everything that waits would fail too.
    def learn(delivery, outcome, sent_at)
      was_down = down?

      case outcome
      in Destination::Retry(wait: nil, exchange:) then miss(delivery, exchange, sent_at)
      in Destination::Retry(wait:) then throttle(wait)
      in Destination::Rejected(exchange:) if down? then miss(delivery, exchange, sent_at)
      in Destination::Delivered | Destination::Rejected then get_up
      end
      return unless was_down && !down?

      causes.outage.unsettled.update_all(answered_at: Time.current)
      causes.settle
    end

    # One that comes during a wait is to a request from before it.
    def miss(delivery, exchange, sent_at)
      return if throttled?

      update_columns(failures: failures + 1, failing_since: failing_since || sent_at, last_answer: exchange.error || status_line(exchange))
      if down? || (failures >= STREAK && others_failed?(delivery))
        update_columns(health: "down")
        Cause.behind(:outage, self, since: failing_since)
        next_turn TRY_EVERY.from_now
      end
    end

    def throttle(wait)
      Delivery.make_due(waiting) if down?
      time = [ wait.seconds.from_now, (next_turn_at if throttled?) ].compact.max
      update_columns(health: "throttled", **STEADY)
      next_turn time
    end

    def get_up
      if down?
        Delivery.make_due(waiting)
        update_columns(health: "catching_up", **STEADY)
        next_turn Time.current
      elsif failures.positive?
        update_columns(STEADY)
      end
    end

    # Tries of a single message say more about that message than about the destination. So there must be more failures in
    # this row than tries of this one, of which postie keeps only the last.
    def others_failed?(delivery)
      [ failures, Attempt::KEPT ].min > delivery.attempts.where(sent_at: failing_since..).count
    end

    def time_after(sent_at)
      return sent_at + gap if sent_at

      down? && @fault ? TRY_EVERY.from_now : Time.current
    end

    def gap
      1.0 / (rate || CATCH_UP_RATE)
    end

    def next_turn(time)
      update_columns(next_turn_at: time)
    end

    # Outside of a turn, another time for the next one needs a job.
    def change_line
      before = locked { next_turn_at.tap { yield } }
      come_for_next_turn if next_turn_at && next_turn_at != before
    end

    # The open pages hear of it when this changes what they say about the destination.
    def locked
      before = nil
      result = with_lock(LOCK) { before = said; yield }
      OpenPages.refresh(:wire) if said != before
      result
    end

    def said
      [ health, failing_since, last_answer, (next_turn_at if throttled?) ]
    end

    # The database keeps the turn in whole microseconds, and the job finds it there.
    def come_for_next_turn
      LineJob.set(wait_until: next_turn_at - SOON).perform_later(id, next_turn_at.floor(6))
    end

    # After a change of its setup, such as a new URL or token, what waits need not wait any longer.
    def try_now
      change_line { next_turn Time.current if down? || throttled? }
    end
end
