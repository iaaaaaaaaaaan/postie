# News for one person of a project, by mail: something fails, or it is over. The row stays until the alert went out, so
# when postie stops in between, the alert goes out again.
class Alert < ApplicationRecord
  # Longer than a mail server takes, which has a minute for each of its answers.
  CLAIMED_FOR = 10.minutes
  GIVE_UP_AFTER = 1.day

  belongs_to :membership

  # The oldest of each person, who never hears that something is over before they hear of it.
  scope :next_ones, -> { where(id: unscoped.group(:membership_id).select("min(id)")).order(:id) }
  scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }

  class << self
    # One after the other. When the mail server does not take one, the others wait for the next run.
    def deliver_all
      where(created_at: ..GIVE_UP_AFTER.ago).delete_all

      while (alert = claim_next)
        break unless alert.deliver
      end
    end

    private
      def claim_next
        transaction do
          alert = next_ones.unclaimed.where(membership: Membership.admins).first
          alert&.tap { alert.update!(claimed_until: CLAIMED_FOR.from_now) }
        end
      end
  end

  # Whether postie is done with it. Else it goes again when its claim is over.
  def deliver
    AlertMailer.alert(self).deliver_now
    destroy!
  rescue *MailDeliveryJob::PASSING => error
    logger.warn "An alert waits for the mail server: #{error.class}"
    false
  rescue => error
    logger.error "An alert was not sent: #{error.class}"
    destroy!
  end
end
