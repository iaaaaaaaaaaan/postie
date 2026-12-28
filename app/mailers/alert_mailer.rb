class AlertMailer < ApplicationMailer
  helper AlertsHelper, TimesHelper

  def alert(alert)
    @alert = alert
    @channel = alert.membership.project.alert_channel
    @places = destinations_url(alert.membership.project, anchor: "alerts")
    mail subject: alert.title, to: alert.membership.user.email_address
  end
end
