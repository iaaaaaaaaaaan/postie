# Whether a cause is repaired: one of its messages goes out again, before the others, for a person who asked. Until it
# arrives, nothing else about its delivery changes. Then the others follow.
class Cause::Check < ApplicationRecord
  FAULTS = 20 # in a row, of a transform that still makes no message, and the others will have the same
  LOST_AFTER = 5.minutes
  NOTHING_TO_SEND = "None of its events makes a message now, so nothing went out."
  STOPPED = "postie stopped before it had an answer, so the message may have arrived."
  FORGOTTEN = "postie did not get to it, so nothing went out."

  belongs_to :cause
  belongs_to :user
  belongs_to :delivery, optional: true

  scope :running, -> { where(ended_at: nil) }

  # Those whose message has not gone yet, oldest first.
  scope :waiting_for, ->(destination) {
    causes = Cause.where(destination:).or(Cause.where(connection: destination.connections))
    running.where(delivery_id: nil, cause: causes).order(:id)
  }

  after_commit -> { OpenPages.refresh(:wire) }

  class << self
    # Nil when one runs already, whoever asked for it.
    def start(cause:, user:)
      check = transaction(requires_new: true) { create!(cause:, user:) }
      cause.target.bring_turn_forward
      check
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # A check is never repeated without a person, since its message can be there although its answer got lost.
    def recover
      running.where(created_at: ...LOST_AFTER.ago).find_each do |check|
        check.stop(check.delivery_id? ? STOPPED : FORGOTTEN)
      end
    end
  end

  def running?
    ended_at.nil?
  end

  def arrived?
    !running? && error.nil?
  end

  # The try of its message, the last one of its delivery since it began, went out and no answer came.
  def answer_lost?
    attempt = delivery&.attempts&.last
    attempt.present? && attempt.sent_at >= created_at && attempt.answer_lost?
  end

  # It failed, and its message can be there all the same: no answer came, or postie stopped before one.
  def may_have_arrived?
    error.present? && (error == STOPPED || answer_lost?)
  end

  # Takes the oldest message that it can send, and ends when there is none. Nil when that one cannot go now.
  def claim
    oldest = cause.candidates.first

    if oldest.nil?
      tap { stop NOTHING_TO_SEND }
    elsif oldest.claim
      tap { update!(delivery: oldest) }
    end
  end

  # Gives the outcome once a message went out, or nil when none did.
  def deliver
    faults = []

    while running?
      result = delivery.check(by: user) { |outcome| end_with(outcome) }
      return result if result.is_a?(Destination::Outcome)

      faults << [ delivery, result.message ] if result.is_a?(Transform::Failed)
      later = claim_after(delivery) if faults.size < FAULTS
      later ? update!(delivery: later) : stop_without_message(*faults.first)
    end
  rescue
    stop "postie failed at it. The log of postie says why." if running?
    raise
  end

  def stop(error)
    update!(error:, ended_at: Time.current)
  end

  private
    def claim_after(delivery)
      transaction do
        cause.candidates.unclaimed.where(id: delivery.id.next..).first&.claim
      end
    end

    # In the transaction that keeps the answer, so either all of it is kept, or nothing.
    def end_with(outcome)
      if outcome.delivered?
        update!(ended_at: Time.current)
        cause.send_rest(user)
      else
        stop cause.target.complaint(outcome.exchange)
      end
    end

    def stop_without_message(delivery = nil, message = NOTHING_TO_SEND)
      update!(delivery:, error: message, ended_at: Time.current)
      nil
    end
end
