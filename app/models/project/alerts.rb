# Who hears of what fails in a project: a channel that somebody chose, or else each admin by mail.
module Project::Alerts
  extend ActiveSupport::Concern

  included do
    belongs_to :alert_destination, class_name: "Destination", optional: true

    validate -> { errors.add(:alert_destination, "is in another project.") },
      if: -> { alert_destination && alert_destination.project_id != id }

    after_update :log_alert_channel, if: :saved_change_to_alert_destination_id?
  end

  # The channel gets a first message, so whoever chose it sees there that alerts arrive. When it does not take that,
  # nothing changes, and this gives what came back.
  def send_alerts_to(destination)
    title = titled("postie sends its alerts here")
    sentences = [ "When messages stop arriving, it says so once, and once more when they arrive again." ]
    outcome = Alert.new(destination:, good: true, title:, sentences:).send_to_channel

    if outcome.delivered?
      update!(alert_destination: destination)
      AlertJob.perform_later # Nobody could hear of some causes until now.
      nil
    else
      destination.complaint(outcome.exchange)
    end
  end

  # Not while it is being deleted. After an undo, it is the channel again.
  def alert_channel
    alert_destination if alert_destination&.staying?
  end

  def alert_readers
    ActionMailer::Base.perform_deliveries ? memberships.where(user: admins) : Membership.none
  end

  def alerts_reach_somebody?
    alert_channel.present? || alert_readers.any?
  end

  # False when nobody can hear of it.
  def alert(title:, **news)
    title = titled(title)

    if alert_channel
      alert_channel.alerts.create!(title:, **news)
    else
      alert_by_mail(title:, **news)
    end
  end

  def alert_by_mail(**news)
    alert_readers.map { |membership| membership.alerts.create!(**news) }.any?
  end

  private
    def titled(title)
      Project.many? ? "#{name}: #{title}" : title
    end

    # In the log of the project, with the names of now. A channel can have another one later, or be gone.
    def log_alert_channel
      ids = saved_change_to_alert_destination_id
      names = ids.map { |id| Destination.where(id:).pick(:name) || "mail" }

      Change.record self, "updated", {
        "alert_destination_id" => ids,
        "names" => { "alert_destination_id" => names }
      }, id
    end
end
