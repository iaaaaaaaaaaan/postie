# A sender that got no answer in time sends the same webhook again, with the same id.
module Event::Repeat
  extend ActiveSupport::Concern

  SAME_WITHIN = 7.days

  included do
    before_create :find_original, if: :sender_id?

    scope :held_back, -> { where(sent_anyway_at: nil).where.not(repeat_of_id: nil) }
  end

  def repeat?
    repeat_of_id?
  end

  def held_back?
    repeat? && sent_anyway_at.nil?
  end

  # Returns how many connections took it.
  def send_anyway
    with_lock do
      if held_back?
        sent = deliver_later
        touch :sent_anyway_at if sent.positive?
        sent
      else
        0
      end
    end
  end

  private
    def find_original
      wait_for_a_copy_that_arrives_now

      same = source.events.lock.where(sender_id:, created_at: SAME_WITHIN.ago..).order(:id).last
      self.repeat_of_id = same.repeat_of_id || same.id if same
    end

    # SQLite lets in one transaction that writes at a time, and Rails starts it only with its first query.
    def wait_for_a_copy_that_arrives_now
      self.class.lease_connection.materialize_transactions
    end
end
