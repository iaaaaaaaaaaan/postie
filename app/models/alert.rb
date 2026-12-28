# News for one reader, a channel or an admin of a project: something fails, or it is over. The row stays until the alert
# went out, so when postie stops in between, the alert goes out again.
#
# A sentence is a text, or a list of texts, times and names of fields: [ "Since ", { "time" => "2026-12-19T13:05:00Z" },
# ", events have come without ", { "code" => "amount" }, "." ]
class Alert < ApplicationRecord
  # Longer than a mail server takes, which has a minute for each of its answers.
  CLAIMED_FOR = 10.minutes
  GIVE_UP_AFTER = 1.day
  CHANNEL_HAS = 1.minute # to take an alert, before the admins get it by mail

  belongs_to :membership, optional: true
  belongs_to :destination, optional: true

  after_create_commit -> { AlertJob.perform_later }

  # The oldest of each reader, who never hears that something is over before they hear of it.
  scope :next_ones, -> {
    where(id: unscoped.group(:membership_id, :destination_id).select("min(id)")).order(:id)
  }
  scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }
  scope :by_mail, -> { where(membership: Membership.admins) }
  scope :late_for_channel, -> { where.not(destination_id: nil).where(created_at: ..CHANNEL_HAS.ago) }

  class << self
    # A channel gets its alerts in the line of its destination, see Destination::Line.
    def deliver_all
      where(created_at: ..GIVE_UP_AFTER.ago).delete_all
      # In a transaction, so that no channel takes one meanwhile.
      transaction { late_for_channel.unclaimed.order(:id).each(&:mail_instead) }
      Destination.where(id: select(:destination_id)).each(&:deliver_later)
      deliver_mails
    end

    private
      # One after the other. When the mail server does not take one, the others wait for the next run.
      def deliver_mails
        while (alert = claim_next_mail)
          break unless alert.deliver
        end
      end

      def claim_next_mail
        transaction { by_mail.next_ones.unclaimed.first&.claim }
      end
  end

  def claim
    tap { update!(claimed_until: CLAIMED_FOR.from_now) }
  end

  def deliver
    destination ? post : mail
  end

  # Gives the outcome, and changes nothing here. A busy server can take too long to make the message.
  def send_to_channel
    made = ChatMessage.new(self).make

    if made.is_a?(Transform::Sent)
      destination.deliver Destination::Message.new(id: nil, payload: made.payload, event: nil)
    else
      Destination::Rejected.new(
        Destination::Exchange.new(request_line: nil, request_headers: {}, request_body: nil, error: made.message)
      )
    end
  end

  # The admins hear of it when the channel does not take it.
  def mail_instead
    transaction do
      destroy!
      destination.project.alert_by_mail(**slice(:title, :sentences, :link_text, :url).symbolize_keys)
    end
  end

  private
    # Gives the outcome, as Delivery#deliver does.
    def post
      outcome = send_to_channel
      outcome.delivered? ? destroy! : mail_instead
      outcome
    end

    # False when the mail server cannot take it now. Then it goes again once its claim is over.
    def mail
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
