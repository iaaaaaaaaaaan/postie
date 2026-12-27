# What becomes of a delivery that failed, and how a person sends one again.
#
# One that never arrived goes again as it is, under its own ID, so a destination that has the message after all can tell.
# One that arrived stays as it is, and a new delivery with an ID of its own sends its event a second time.
module Delivery::Again
  extend ActiveSupport::Concern

  # The sender sent the event again, and another copy goes through the same connection. A CROSS JOIN keeps SQLite to this
  # order. By itself it reads all deliveries of the connection for each of these.
  COPIES = <<~SQL
    SELECT 1 FROM events mine
    CROSS JOIN events copies ON copies.source_id = mine.source_id AND copies.sender_id = mine.sender_id AND copies.id <> mine.id
      AND coalesce(copies.repeat_of_id, copies.id) = coalesce(mine.repeat_of_id, mine.id)
    CROSS JOIN deliveries others ON others.event_id = copies.id AND others.connection_id = deliveries.connection_id
    WHERE mine.id = deliveries.event_id
  SQL

  included do
    belongs_to :cause, optional: true
    belongs_to :resent_by, class_name: "User", optional: true
    belongs_to :dismissed_by, class_name: "User", optional: true
    belongs_to :resend_of, class_name: "Delivery", optional: true
    has_one :resend, class_name: "Delivery", foreign_key: :resend_of_id, inverse_of: :resend_of

    scope :unsettled, -> { where(status: %i[ pending failed ]) }

    # The last one of each connection for an event. A person sees this one, and decides on it.
    scope :newest, -> {
      where.not(Delivery.from("deliveries resends").where("resends.resend_of_id = deliveries.id").select("1").arel.exists)
    }

    # Those whose event is there as another copy, or on its way. Of two copies that go together, the first is the one.
    scope :as_copies, ->(together = none) {
      where("EXISTS (#{COPIES} AND (others.status IN ('delivered', 'pending') OR (others.id < deliveries.id AND others.id IN (?))))", together.select(:id))
    }

    # The cause that it leaves can be over now.
    after_update_commit if: :saved_change_to_status? do
      left = failed? ? cause_id_previously_was : cause_id
      Cause.where(id: left).settle if left
    end
  end

  # Each of these runs with the deliveries that it is called on as the scope of every query, so what looks at others is unscoped.
  class_methods do
    # These wait for their turn again, with their 3 days from now. Whatever else they became since a person saw them stays: one
    # that arrived, one that waits already, and one that a check sends right now. Returns how many go.
    def send_again(by:)
      ended = where(status: %i[ failed skipped dismissed ])

      in_lines_of(ended) do
        change(failed.as_copies(ended), **dismissed_by(nil))
        change ended.excluding(ended.as_copies(ended)), status: :pending, next_attempt_at: Time.current, give_up_at: Delivery::GIVE_UP_AFTER.from_now,
          last_error: nil, skip_reason: nil, resent_at: Time.current, resent_by_id: by.id, dismissed_at: nil, dismissed_by_id: nil
      end
    end

    # Sends these events once more on purpose. Of two people who ask for the same one, the first gets it. Returns how many go.
    def send_second_time(by:)
      now = Time.current
      rows = delivered.joins(:connection).order(:event_id, :id).pluck(:id, :event_id, :connection_id, "connections.destination_id").map do |id, event_id, connection_id, destination_id|
        { resend_of_id: id, event_id:, connection_id:, destination_id:, resent_at: now, resent_by_id: by.id,
          next_attempt_at: now, give_up_at: now + Delivery::GIVE_UP_AFTER }
      end
      return 0 if rows.empty?

      in_lines_of(delivered) { unscoped { insert_all(rows, unique_by: :index_deliveries_on_resend_of_id).length } }
    end

    def dismiss(by:)
      causes = Cause.where(id: failed.distinct.pluck(:cause_id))

      change(failed, **dismissed_by(by)).tap { unscoped { causes.settle } }
    end

    # Nobody has to decide about these.
    def dismiss_copies
      change failed.as_copies, **dismissed_by(nil)
    end

    private
      # The lines start with what the block lets go, all of it or nothing, so they bring it out oldest first.
      def in_lines_of(deliveries)
        transaction do
          destinations = Destination.where(id: Connection.where(id: deliveries.distinct.pluck(:connection_id)).select(:destination_id)).order(:id).to_a

          yield.tap { |count| unscoped { destinations.each(&:line_up) } if count.positive? }
        end
      end

      def dismissed_by(user)
        { status: :dismissed, dismissed_at: Time.current, dismissed_by_id: user&.id }
      end

      # The page of each event hears of it too, as of a change to one delivery.
      def change(deliveries, **changes)
        transaction do
          changing = deliveries.unclaimed.lock.pluck(:id, :event_id).to_h

          unscoped { where(id: changing.keys).update_all(updated_at: Time.current, **changes) }.tap do |count|
            events = changing.values.uniq.map { Event.new(id: it) }
            ActiveRecord.after_all_transactions_commit { OpenPages.refresh(:wire, *events) } if count.positive?
          end
        end
      end
  end

  # A person sent it again, and nothing holds it up.
  def going_again?
    return @going_again if defined? @going_again

    @going_again = pending? && resent_at? && resend_of_id.nil? && !tried? && (wait.nil? || (wait == :turn && before_in_line.none?))
  end

  # Of what a person sent again, the first try since then.
  def first_try_again
    attempts.find { it.sent_at >= resent_at } if resent_at? && resend_of_id.nil?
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

  # Where a try went out and no answer came, so its message can be there all the same, or nil. It goes again under its own ID
  # for that.
  def answer_lost_at
    attempts.reverse.find(&:answer_lost?)&.destination
  end

  # Sends one that failed or waits, for a check of its cause. Gives the outcome with the time, or the result of the transform when
  # there is no message, or nil when another job has it. Only a message that arrived changes more of it than where it went. The
  # block gets the first two in the same transaction.
  def check(by:, &)
    claim_from(Delivery.unsettled) { run_check(by, &) }
  end

  private
    def run_check(user)
      result = transformed
      finish { end_with(result) } if result.is_a?(Transform::Skipped)
      return result unless result.is_a?(Transform::Sent)

      outcome, sent_at, duration = send_out(result)
      transaction do
        record(outcome, sent_at, duration)
        finish { keep_check(outcome, sent_at, user) }
        yield outcome, sent_at
      end
      [ outcome, sent_at ]
    rescue Destination::Unready => error
      Transform::Failed.new(message: error.message)
    end

    def keep_check(outcome, sent_at, user)
      if outcome.is_a?(Destination::Delivered)
        update!(status: :delivered, delivered_at: Time.current, last_error: nil, resent_at: sent_at, resent_by: user)
      else
        update_columns(destination_id:)
      end
    end
end
