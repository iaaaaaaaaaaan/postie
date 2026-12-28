# Whether a cause is repaired: one of its messages goes out again, before the others, for a person who asked. Until it
# arrives, nothing else about its delivery changes. Then the others follow. One that fails for what is in it says
# nothing about the others, so the next one goes out in its place.
class Cause::Check < ApplicationRecord
  FAULTS = 20 # in a row, and the others will have the same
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

  after_commit -> { OpenPages.refresh { cause.project } }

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
      running.where(updated_at: ...LOST_AFTER.ago).find_each do |check|
        check.stop(check.delivery_id? ? STOPPED : check.error || FORGOTTEN)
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

  def messages_tried
    (refused_ids | [ delivery_id ]).compact.size
  end

  # Takes the oldest message that it can send, and ends when there is none. Nil when that one cannot go now.
  def claim
    oldest = candidates_after(refused_ids.last).first

    if oldest.nil?
      tap { stop first_error }
    elsif oldest.claim
      tap { update!(delivery: oldest) }
    end
  end

  # Gives the outcome once a message went out, or nil when none did. After one that was refused for itself, the check
  # goes on with its next turn.
  def deliver
    faults = []

    while running?
      result = delivery.check(by: user) { |outcome| end_with(outcome) }
      return result if result.is_a?(Destination::Outcome)

      faults << [ delivery, result.message ] if result.is_a?(Transform::Failed)
      later = claim_next if faults.size < FAULTS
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
    def claim_next
      transaction { candidates_after(delivery_id).unclaimed.first&.claim }
    end

    def candidates_after(id)
      cause.candidates.where(id: id.to_i.next..)
    end

    # In the transaction that keeps the answer, so either all of it is kept, or nothing.
    def end_with(outcome)
      complaint = cause.target.complaint(outcome.exchange)

      if outcome.delivered?
        update!(error: nil, ended_at: Time.current)
        cause.send_rest(user)
      elsif refused_for_itself?(outcome)
        pass_over(complaint)
      else
        stop complaint
      end
    end

    def refused_for_itself?(outcome)
      outcome.rejected? && !cause.target.down? && cause.target.fault_in(outcome.exchange) == :message
    end

    def pass_over(complaint)
      self.refused_ids += [ delivery_id ]
      self.error ||= complaint

      if refused_ids.size < FAULTS && candidates_after(delivery_id).any?
        update!(delivery: nil)
      else
        stop error
      end
    end

    # What a check says that ends without another answer.
    def first_error
      error || NOTHING_TO_SEND
    end

    def stop_without_message(delivery = nil, message = first_error)
      update!(delivery:, error: message, ended_at: Time.current)
      nil
    end
end
