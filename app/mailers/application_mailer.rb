class ApplicationMailer < ActionMailer::Base
  self.delivery_job = MailDeliveryJob
  layout "mailer"

  # An honest mail server can hold its greeting back, and scan a mail before it takes it. When postie leaves too early, the
  # server may still take the mail, and each new try sends the person one more.
  TIME_LIMIT = 2.minutes

  # The mail is made by now, so this is the talk with the mail server alone.
  around_deliver ->(_, deliver) { Deadline.enforce(TIME_LIMIT, &deliver) }
end
