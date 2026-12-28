# The way of every message to its destination. A DeliveryJob takes a turn: it claims the oldest delivery that is due,
# sends it, and comes back for the next one. A destination has only a few places for what is on its way, so a slow one
# leaves the other threads of config/queue.yml to the others.
#
# A destination with a rate gets its deliveries in a line, one at a time with a pause after each. Any other one has a
# line until nothing waits in it any more, after one of these:
#
#   throttled    it asked postie to wait, until next_turn_at
#   down         it answers "try again", so postie tries it every 5 minutes, until a message gets through
#   catching_up  it answers again, and gets what waited
#
# An alert goes before all others, see Alert.
#
# Whoever took a turn comes back at next_turn_at. So a job that comes too early, or finds no free place, has nothing
# to do. For a job that was lost, Delivery.recover makes another.
module Destination::Line
  extend ActiveSupport::Concern

  PLACES = 2
  STREAK = 3 # times "try again" in a row, and the destination is down
  TRY_EVERY = 5.minutes
  CATCH_UP_RATE = 10 # a second, for a destination without a rate
  LARGE_EVENT_WAIT = 1.second # before it asks again whether another one is still on its way

  STEADY = { failures: 0, failing_since: nil, last_answer: nil }

  included do
    has_many :connections

    enum :health, %w[ up throttled down catching_up ].index_by(&:itself)

    after_update_commit :bring_turn_forward, if: :saved_change_to_config?

    scope :whose_turn_it_is, -> {
      with_due_deliveries = Delivery.waiting.due.joins(:connection).select("connections.destination_id")
      where(next_turn_at: ..Time.current).or(where(next_turn_at: nil, id: with_due_deliveries))
    }
  end

  # The most requests a second that this destination may get, or nil. A kind says what its platform allows.
  def rate
  end

  def line?
    rate.present? || next_turn_at.present? || !up?
  end

  # How many deliveries can be on their way at once.
  def places
    line? ? 1 : PLACES
  end

  def turn_now?
    next_turn_at.nil? || !next_turn_at.future?
  end

  def deliver_later(at = next_turn_at)
    DeliveryJob.set(wait_until: at).perform_later(id)
  end

  # What waits goes out one at a time, oldest first.
  def line_up
    change { update_columns(next_turn_at: Time.current) if next_turn_at.nil? }
    deliver_later
  end

  # For a person who starts a check or changes the setup, and does not want to wait for the next try.
  def bring_turn_forward
    change { update_columns(next_turn_at: Time.current) if down? || throttled? }
    deliver_later
  end

  # Sends the next delivery, or the message of a check.
  def take_turn
    turn = change { start_turn } or return

    begin
      down? ? try_out(turn) : carry_out(turn)
    ensure
      reload.deliver_later
    end
  end

  # What the answer to a delivery says about the destination.
  def hear(delivery, outcome, sent_at)
    change do
      learn(delivery, outcome, sent_at)
      update_columns(next_turn_at: [ next_turn_at, sent_at + gap ].compact.max) if line?
    end
  end

  private
    def start_turn
      return unless turn_now? && free_place?

      turn = next_alert || Cause::Check.waiting_for(self).first || next_delivery

      if turn.nil?
        end_line
      elsif turn.claim
        pause if line?
        turn
      else
        wait_for_large_event
      end
    end

    # By connection, SQLite would read all deliveries that a connection ever had.
    def free_place?
      taken = Delivery.claimed.joins(:connection).pluck("connections.destination_id").count(id)
      taken < places
    end

    # One at a time. It takes no place from the messages, and no try while the destination is down.
    def next_alert
      alerts.order(:id).first unless down? || alerts.claimed.any?
    end

    def next_delivery
      due = down? ? waiting : waiting.due
      due.unclaimed.order(:id).first
    end

    # What waits for this destination, without what waits for a paused connection.
    def waiting
      Delivery.waiting.where(connection: connections)
    end

    def pause
      length = down? ? TRY_EVERY : gap
      update_columns(next_turn_at: length.from_now, health: throttled? ? "up" : health)
    end

    def gap
      (1.0 / (rate || CATCH_UP_RATE)).seconds
    end

    def end_line
      update_columns(next_turn_at: nil, health: down? ? "down" : "up") if line?
      nil
    end

    def wait_for_large_event
      update_columns(next_turn_at: LARGE_EVENT_WAIT.from_now)
      deliver_later
      nil
    end

    # When nothing went out, the next delivery goes at once, unless the answer to another one asks to wait.
    def carry_out(turn)
      sent = turn.deliver
      change { update_columns(next_turn_at: Time.current) if next_turn_at && !throttled? } unless sent
    end

    # A message that the destination stumbles over says nothing about the others. So when the oldest does not get
    # through, the one that waits longest for a try goes too.
    def try_out(turn)
      carry_out turn
    ensure
      try_another_than(turn) if turn.is_a?(Delivery) && reload.down?
    end

    def try_another_than(delivery)
      another = change do
        others = waiting.unclaimed.where.not(id: delivery.id)
        others.order(:next_attempt_at, :id).first&.claim
      end
      another&.deliver
    end

    # A refusal shows that the destination works, but not while it is down. What answers then can be a proxy with
    # a 404, or the destination without its old token, and everything that waits would fail too.
    def learn(delivery, outcome, sent_at)
      if outcome.retry? && outcome.wait
        throttle outcome.wait
      elsif outcome.retry? || (outcome.rejected? && down?)
        miss delivery, outcome.exchange, sent_at
      else
        get_up
      end
    end

    # One that comes during a wait is to a request from before it.
    def miss(delivery, exchange, sent_at)
      return if throttled?

      update_columns(
        failures: failures + 1,
        failing_since: failing_since || sent_at,
        last_answer: exchange.error || status_line(exchange.response_code)
      )
      go_down if !down? && failures >= STREAK && others_failed?(delivery)
      give_up_on_what_waited_too_long if down?
    end

    def give_up_on_what_waited_too_long
      cause = Cause.behind(:outage, self, since: failing_since)
      waiting.give_up(cause) if cause
    end

    def go_down
      update_columns(health: "down", next_turn_at: TRY_EVERY.from_now)
    end

    def throttle(wait)
      was_down = down?
      time = [ wait.seconds.from_now, (next_turn_at if throttled?) ].compact.max
      update_columns(health: "throttled", next_turn_at: time, **STEADY)
      let_go_of_what_waited if was_down
    end

    def get_up
      if down?
        update_columns(health: "catching_up", next_turn_at: Time.current, **STEADY)
        let_go_of_what_waited
      elsif failures.positive?
        update_columns(STEADY)
      end
    end

    def let_go_of_what_waited
      Delivery.make_due(waiting)
      causes.outage.unsettled.update_all(answered_at: Time.current)
      causes.settle
    end

    # Tries of a single message say more about that message than about the destination. So there must be more failures
    # in this row than tries of this one, of which postie keeps only the last.
    def others_failed?(delivery)
      [ failures, Attempt::KEPT ].min > delivery.attempts.where(sent_at: failing_since..).count
    end

    # The open pages hear of it when this changes what they say about the destination.
    def change
      before = nil
      result = with_lock { before = said; yield }
      OpenPages.refresh { project } if said != before
      result
    end

    def said
      [ health, failing_since, last_answer, (next_turn_at if throttled?) ]
    end
end
