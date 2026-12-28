# News for one admin of a project, by mail: something fails, or it is over. The row stays until the alert went out, so
# when postie stops in between, the alert goes out again.
class Alert < ApplicationRecord
  # A mail server can take a mail and then hang up without a word, so each try can bring one more.
  TRIES = 5
  # Longer than a mail server takes, which has a minute for each of its answers. After each try, four times as long.
  FIRST_WAIT = 10.minutes

  belongs_to :membership

  # The oldest about each thing, so nobody hears that it is over before they hear of it.
  scope :next_ones, -> { where(id: unscoped.group(:membership_id, :about).select("min(id)")).order(:id) }
  scope :unclaimed, -> { where(claimed_until: [ nil, ..Time.current ]) }

  class << self
    # One after the other. When the mail server does not take one, the others wait for the next run.
    def deliver_all
      while (alert = claim_next)
        break unless alert.deliver
      end
    end

    private
      def claim_next
        transaction { next_ones.unclaimed.first&.claim }
      end
  end

  def claim
    wait = FIRST_WAIT * 4**tries
    tap { update!(tries: tries + 1, claimed_until: wait.from_now) }
  end

  # False when it did not go out. Then it goes again when its claim is over.
  def deliver
    AlertMailer.alert(self).deliver_now if to_an_admin?
    destroy!
  rescue Net::SMTPFatalError => error # as for an address that does not exist
    give_up error
  rescue => error
    tries < TRIES ? wait(error) : give_up(error)
  end

  private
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
