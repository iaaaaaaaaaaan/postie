class AlertMailer < ApplicationMailer
  def alert(alert)
    @alert = alert
    mail subject: alert.title, to: alert.membership.user.email_address
  end
end
