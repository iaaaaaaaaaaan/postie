# News for one reader, a channel or an admin of a project: something fails, or it is over. The row stays until the alert
# went out, so when postie stops in between, the alert goes out again.
#
# A sentence is a text, or a list of texts, times and names of fields: [ "Since ", { "time" => "2026-12-19T13:05:00Z" },
# ", events have come without ", { "code" => "amount" }, "." ]
class Alert < ApplicationRecord
  # A mail server can take a mail and then hang up without a word, so each try can bring one more.
  TRIES = 5
  # Longer than a mail server takes, which has a minute for each of its answers. After each try, four times as long.
  FIRST_WAIT = 10.minutes
  CHANNEL_HAS = 1.minute # to take an alert, before the admins get it by mail

  belongs_to :membership, optional: true
  belongs_to :destination, optional: true

  after_create_commit -> { AlertJob.perform_later }

  scope :claimed, -> { where.not(claimed_until: ..Time.current) }
  scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }

  # The oldest about each thing, so nobody hears that it is over before they hear of it.
  scope :next_mails, -> {
    mails = where(destination: nil)
    mails.where(id: mails.unscope(:order).group(:membership_id, :about).select("min(id)")).order(:id)
  }
  scope :late_for_channel, -> { where.not(destination: nil).where(created_at: ..CHANNEL_HAS.ago) }

  class << self
    # A channel gets its alerts in the line of its destination, see Destination::Line.
    def deliver_all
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
        transaction { next_mails.unclaimed.first&.claim }
      end
  end

  def claim
    wait = FIRST_WAIT * 4**tries
    tap { update!(tries: tries + 1, claimed_until: wait.from_now) }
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
      destination.project.alert_by_mail(**slice(:about, :title, :sentences, :link_text, :url).symbolize_keys)
    end
  end

  private
    # Gives the outcome, as Delivery#deliver does.
    def post
      outcome = send_to_channel
      outcome.delivered? ? destroy! : mail_instead
      outcome
    end

    # False when it did not go out. Then it goes again when its claim is over.
    def mail
      AlertMailer.alert(self).deliver_now if to_an_admin?
      destroy!
    rescue Net::SMTPFatalError => error # as for an address that does not exist
      give_up error
    rescue => error
      tries < TRIES ? wait(error) : give_up(error)
    end

    def to_an_admin?
      membership.project.admins.include?(membership.user)
    end

    def wait(error)
      logger.warn "An alert did not go out, and goes again later: #{error.class}"
      false
    end

    def give_up(error)
      logger.error "An alert did not go out: #{error.class}"
      destroy!
    end
end
