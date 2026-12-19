# The line of a destination: its deliveries go one at a time, oldest first. It forms when the destination has a
# rate, and when it cannot take deliveries as they come. Any other delivery goes as soon as its job runs, next
# to others.
#
#   up          takes deliveries
#   throttled   asked postie to wait, until next_turn_at
#   down        answers "try again", so postie holds its deliveries and tries it every 5 minutes, until one gets through
#   catching_up takes deliveries again, and gets those that waited
#
# The line moves while next_turn_at is set. A turn sends one delivery, sets the time of the next turn, and leaves
# a LineJob for it. A job too many finds no turn to take. For a job that was lost, Delivery.recover makes another.
#
# What has the address has the line. For an AI agent that is each Subscription, so a dead URL holds only its own.
module Destination::Line
  extend ActiveSupport::Concern

  STREAK = 3 # times "try again" in a row, and the destination is down
  TRY_EVERY = 5.minutes
  CATCH_UP_RATE = 10 # a second, for a destination without a rate
  SOON = 1.second

  # More than a turn takes, unless a slow mail server has the first message of its thread. After it, the line goes on
  # without the job that took the turn. A delivery that is still on its way keeps its lock, so none goes twice.
  TURN = 1.minute

  # How early a turn may be. A clock can be a little behind, and a turn that no job takes stops the line.
  EARLY = 0.005.seconds

  # FOR UPDATE would hold up a new connection to this destination.
  LOCK = "FOR NO KEY UPDATE"

  STEADY = { failures: 0, failing_since: nil, last_answer: nil }

  included do
    enum :health, %w[ up throttled down catching_up ].index_by(&:itself)
  end

  # The most requests a second that this destination may get, or nil. A kind says what its platform allows.
  def rate = nil

  # How long its pace takes for that many messages, with the time until the queue looks for each job.
  def seconds_for(messages)
    rate ? messages * (gap + SOON) : 0
  end

  def line?
    rate.present? || next_turn_at.present? || !up?
  end

  # Starts the line, unless it moves already.
  def line_up
    with_lock(LOCK) { next_turn [ next_turn_at, Time.current ].compact.max if next_turn_at.nil? || next_turn_at < SOON.from_now }
  end

  def take_turn
    delivery = with_lock(LOCK) { start_turn } or return
    outcome, sent_at = down? ? try_out(delivery) : try_one(delivery)

    with_lock(LOCK) do
      learn(outcome, sent_at) if outcome
      next_turn time_after(sent_at) unless outcome && (throttled? || down?)
    end
    raise @fault if @fault
  end

  # What the answer to a delivery outside of the line says about the destination.
  def hear(outcome, sent_at)
    with_lock(LOCK) { learn(outcome, sent_at) }
  end

  private
    # What waits for this destination, without what waits for a paused connection.
    def waiting
      Delivery.waiting.where(connection: connections)
    end

    # The delivery whose turn it is. Without one, the line ends.
    def start_turn
      return if next_turn_at.nil? || next_turn_at > EARLY.from_now

      delivery = (down? ? waiting : waiting.due).order(:id).lock("FOR UPDATE SKIP LOCKED").first
      steady = throttled? || (catching_up? && delivery.nil?)
      update_columns(next_turn_at: (TURN.from_now if delivery), health: steady ? "up" : health)
      delivery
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
    def learn(outcome, sent_at)
      case outcome
      in Destination::Retry(wait: nil, exchange:) then miss(exchange, sent_at)
      in Destination::Retry(wait:) then throttle(wait)
      in Destination::Rejected(exchange:) if down? then miss(exchange, sent_at)
      in Destination::Delivered | Destination::Rejected then get_up
      end
    end

    # One that comes during a wait is to a request from before it.
    def miss(exchange, sent_at)
      return if throttled?

      update_columns(failures: failures + 1, failing_since: failing_since || sent_at, last_answer: exchange.error || status_line(exchange))
      if down? || (failures >= STREAK && several_failed?)
        update_columns(health: "down")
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

    # Tries of a single delivery say more about that delivery than about the destination.
    def several_failed?
      Attempt.where(delivery: waiting, sent_at: failing_since..).distinct.count(:delivery_id) > 1
    end

    def time_after(sent_at)
      return sent_at + gap if sent_at

      down? && @fault ? TRY_EVERY.from_now : Time.current
    end

    def line_job = LineJob

    def gap
      1.0 / (rate || CATCH_UP_RATE)
    end

    # The job for a turn that comes soon runs now and waits by itself, since the queue looks for later jobs only
    # once a second. It holds a thread, so only when more is due.
    def next_turn(time)
      update_columns(next_turn_at: time)
      job = time.future? && (time > SOON.from_now || waiting.due.none?) ? line_job.set(wait_until: time) : line_job
      job.perform_later(id)
    end

    # After a change of its setup, such as a new URL or token, what waits need not wait any longer.
    def try_now
      with_lock(LOCK) { next_turn Time.current if down? || throttled? }
    end
end
