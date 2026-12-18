# A sender that got no answer in time sends the same webhook again, with the same id. postie keeps the copy as an event,
# and sends it nowhere until a person says so.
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

  # Sends a repeat after all, once. Returns how many connections took it.
  def send_anyway
    with_lock do
      held_back? ? deliver_later.tap { |sent| touch(:sent_anyway_at) if sent.positive? } : 0
    end
  end

  private
    # The lock makes a copy that arrives at the same moment wait, and then it finds this event.
    def find_original
      self.class.lease_connection.execute self.class.sanitize_sql([ "SELECT pg_advisory_xact_lock(hashtextextended(?, 0))", "#{source_id} #{sender_id}" ])

      same = source.events.where(sender_id:, created_at: SAME_WITHIN.ago..).order(:id).last
      self.repeat_of_id = same && (same.repeat_of_id || same.id)
    end
end
