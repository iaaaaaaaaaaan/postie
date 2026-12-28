# What becomes of a delivery that failed, and how a person sends one again.
#
# One that never arrived goes again as it is, under its own ID, so a destination that has the message after all can
# tell. One that arrived stays as it is, and a new delivery with an ID of its own sends its event a second time.
module Delivery::Again
  extend ActiveSupport::Concern

  included do
    belongs_to :cause, optional: true
    belongs_to :resent_by, class_name: "User", optional: true
    belongs_to :dismissed_by, class_name: "User", optional: true
    belongs_to :resend_of, class_name: "Delivery", optional: true
    has_one :resend, class_name: "Delivery", foreign_key: :resend_of_id, inverse_of: :resend_of

    scope :unsettled, -> { where(status: %i[ pending failed ]) }
    scope :may_have_arrived, -> { where(Attempt.where("delivery_id = deliveries.id AND answer_lost").arel.exists) }

    # The last one of each connection for an event. A person sees this one, and decides on it.
    scope :newest, -> { where.missing(:resend) }

    # The cause that it leaves can be over now.
    after_update_commit if: :saved_change_to_status? do
      left = failed? ? cause_id_previously_was : cause_id
      Cause.where(id: left).settle if left
    end
  end

  # Each of these runs with the deliveries that it is called on as the scope of every query, so what looks at others
  # is unscoped.
  class_methods do
    # These wait for their turn again, with their 3 days from now. Whatever else they became since a person saw them
    # stays: one that arrived, one that waits already, and one that a check sends right now. Returns how many go.
    def send_again(by:)
      ended = staying.where(status: %i[ failed skipped dismissed ])

      in_lines_of(ended) { change ended, **sent_again_by(by) }
    end

    # Sends these events once more on purpose. Of two people who ask for the same one, the first gets it. Returns how
    # many go.
    def send_second_time(by:)
      arrived = staying.delivered
      repeats = repeats_of(arrived, by)

      if repeats.empty?
        0
      else
        in_lines_of(arrived) { unscoped { insert_all(repeats, unique_by: :index_deliveries_on_resend_of_id).length } }
      end
    end

    # Returns how many go.
    def dismiss(by:)
      unneeded = staying.failed
      causes = Cause.where(id: unneeded.distinct.pluck(:cause_id))
      count = change(unneeded, status: :dismissed, dismissed_at: Time.current, dismissed_by_id: by&.id)

      unscoped { causes.settle }
      count
    end

    # Those whose time is over, after another one showed that their destination is still down.
    def give_up(cause)
      over = where(give_up_at: ..Time.current)
      change over, status: :failed, cause_id: cause.id, destination_id: cause.destination_id,
        last_error: Delivery::GAVE_UP
    end

    private
      def sent_again_by(user)
        {
          status: :pending,
          next_attempt_at: Time.current,
          give_up_at: Delivery::GIVE_UP_AFTER.from_now,
          resent_at: Time.current,
          resent_by_id: user.id,
          last_error: nil,
          skip_reason: nil,
          dismissed_at: nil,
          dismissed_by_id: nil
        }
      end

      def repeats_of(arrived, user)
        now = Time.current
        columns = [ :id, :event_id, :connection_id, "connections.destination_id" ]
        rows = arrived.joins(:connection).order(:event_id, :id).pluck(*columns)

        rows.map do |id, event_id, connection_id, destination_id|
          {
            resend_of_id: id,
            event_id:,
            connection_id:,
            destination_id:,
            resent_at: now,
            resent_by_id: user.id,
            next_attempt_at: now,
            give_up_at: now + Delivery::GIVE_UP_AFTER
          }
        end
      end

      # The lines start with what the block lets go, all of it or nothing, so they bring it out oldest first.
      def in_lines_of(deliveries)
        transaction do
          connections = Connection.where(id: deliveries.distinct.pluck(:connection_id))
          destinations = Destination.where(id: connections.select(:destination_id)).order(:id).to_a
          count = yield

          unscoped { destinations.each(&:line_up) } if count.positive?
          count
        end
      end

      # The page of each event hears of it too, as of a change to one delivery.
      def change(deliveries, **changes)
        transaction do
          ids, event_ids, connection_ids = deliveries.unclaimed.lock.pluck(:id, :event_id, :connection_id).transpose
          projects = Project.where(id: Connection.where(id: connection_ids).select(:project_id)).to_a
          events = event_ids.to_a.uniq.map { |id| Event.new(id:) }
          count = unscoped { where(id: ids).update_all(updated_at: Time.current, **changes) }

          ActiveRecord.after_all_transactions_commit { OpenPages.refresh { [ *projects, *events ] } } if count.positive?
          count
        end
      end
  end

  # A person sent it again, and nothing holds it up.
  def going_again?
    return @going_again if defined? @going_again

    @going_again = pending? && sent_again? && !tried? && goes_next?
  end

  # Of what a person sent again, the first try since then.
  def first_try_again
    attempts.find { |attempt| attempt.sent_at >= resent_at } if sent_again?
  end

  def repairable?
    (failed? || pending?) && cause&.lasting? && cause.editable.present?
  end

  def first_press
    if cause
      cause.first_press
    else
      :send
    end
  end

  # Where a try went out and no answer came, so its message can be there all the same, or nil. It goes again under its
  # own ID for that.
  def answer_lost_at
    attempts.reverse.find(&:answer_lost?)&.destination
  end

  # Sends one that failed or waits, for a check of its cause. Gives the outcome, which the block gets in the
  # transaction that keeps it, or the result of the transform when there is no message. Only a message that arrived
  # changes more of it than where it went.
  def check(by:, &)
    in_claim { run_check(by, &) }
  end

  private
    # The same delivery, and not a second one of its event.
    def sent_again?
      resent_at? && resend_of_id.nil?
    end

    def goes_next?
      wait.nil? || (wait == :turn && due_deliveries_before_this_one.none?)
    end

    def run_check(user)
      result = transformed
      finish { end_with(result) } if result.is_a?(Transform::Skipped)
      return result unless result.is_a?(Transform::Sent)

      outcome, sent_at, duration = send_out(result)
      transaction do
        record(outcome, sent_at, duration)
        finish { keep_check(outcome, sent_at, user) }
        yield outcome
      end
      target.hear(self, outcome, sent_at)
      outcome
    end

    def keep_check(outcome, sent_at, user)
      if outcome.delivered?
        update!(status: :delivered, delivered_at: Time.current, last_error: nil, resent_at: sent_at, resent_by: user)
      else
        update_columns(destination_id:)
        update_columns(next_attempt_at: Time.current) if pending?
      end
    end
end
