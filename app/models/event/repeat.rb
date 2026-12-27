# A sender that got no answer in time sends the same webhook again, with the same id.
module Event::Repeat
  extend ActiveSupport::Concern

  SAME_WITHIN = 7.days

  included do
    before_create :find_original, if: :sender_id?
  end

  def repeat?
    repeat_of_id?
  end

  def sent_anyway?
    repeat? && sent_at?
  end

  private
    def find_original
      # The first query of a transaction waits for any other that writes, so of two copies the second finds the first.
      same = source.events.lock.where(sender_id:, created_at: SAME_WITHIN.ago..).order(:id).last
      self.repeat_of_id = same.repeat_of_id || same.id if same
    end

    def dismiss_failed_copies
      Delivery.where(event: copies, connection: deliveries.select(:connection_id)).dismiss(by: nil)
    end

    def copies
      same_id = source.events.where(sender_id:)
      same_id.where(id: repeat_of_id).or(same_id.where(repeat_of_id:)).excluding(self)
    end
end
