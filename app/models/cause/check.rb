# Whether a cause is repaired: one of its messages goes out again, before the others, for a person who asked. Until it
# arrives, nothing else about its delivery changes. Then the others follow.
class Cause::Check < ApplicationRecord
  FAULTS = 20 # in a row, of a transform that still makes no message, and the others will have the same
  STOPPED = "postie stopped before it had an answer, so the message may have arrived."

  belongs_to :cause
  belongs_to :user
  belongs_to :delivery, optional: true

  scope :running, -> { where(ended_at: nil) }

  # Those whose message has not gone yet, oldest first.
  scope :waiting_for, ->(destination) {
    running.where(delivery_id: nil, cause: Cause.where(destination:).or(Cause.where(connection: destination.connections))).order(:id)
  }

  after_commit -> { OpenPages.refresh(:wire) }

  class << self
    # Nil when one runs already, whoever asked for it.
    def start(cause:, user:)
      check = transaction(requires_new: true) { create!(cause:, user:) }
      cause.target.take_check(check)
      check
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # A check is never repeated without a person, since its message can be there although its answer got lost.
    def recover
      running.where(created_at: ...Delivery::LOST_AFTER.ago).find_each do |check|
        check.stop(check.delivery_id? ? STOPPED : "postie did not get to it, so nothing went out.")
      end
    end
  end

  def running? = ended_at.nil?
  def arrived? = !running? && error.nil?

  # The try of its message, the last one of its delivery since it began, went out and no answer came.
  def answer_lost?
    attempt = delivery&.attempts&.last
    attempt.present? && attempt.sent_at >= created_at && attempt.answer_lost?
  end

  # It failed, and its message can be there all the same: no answer came, or postie stopped before one.
  def may_have_arrived?
    error.present? && (error == STOPPED || answer_lost?)
  end

  # Outside of a line. Its answer says how the destination is, as the answer to a turn does.
  def run
    delivery, outcome, sent_at = send_one
    cause.target.hear(delivery, outcome, sent_at) if outcome
  end

  # Gives the delivery whose message went out, with the outcome and when it went, or nil when none did.
  def send_one
    return unless claim

    faults = []
    cause.candidates.in_batches(of: 1, load: true).each do |(candidate)|
      update_columns(delivery_id: candidate.id)
      result, sent_at = candidate.check(by: user) { |outcome| end_with(outcome) }

      case result
      in nil | Transform::Skipped then next
      in Transform::Failed(message:) then (faults << [ candidate, message ]).size < FAULTS ? next : break
      in outcome then return [ candidate, outcome, sent_at ]
      end
    end
    stop_without_message(*faults.first)
    nil
  rescue
    stop "postie failed at it. The log of postie says why." if running?
    raise
  end

  def stop(error)
    update!(error:, ended_at: Time.current)
  end

  private
    # Of two jobs that find it at the same moment, the first takes it with its oldest message, and the other one leaves it.
    def claim
      with_lock do
        next false unless running? && delivery_id.nil?

        first = cause.candidates.first
        first ? update!(delivery: first) : stop_without_message
        first.present?
      end
    end

    # In the transaction that keeps the answer, so either all of it is kept, or nothing.
    def end_with(outcome)
      return stop(cause.target.complaint(outcome.exchange)) unless outcome.is_a?(Destination::Delivered)

      update!(ended_at: Time.current)
      cause.send_rest(user)
    end

    def stop_without_message(delivery = nil, message = "None of its events makes a message now, so nothing went out.")
      update!(delivery:)
      stop message
    end
end
