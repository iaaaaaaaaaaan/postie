class ApplicationMailer < ActionMailer::Base
  self.delivery_job = MailDeliveryJob
  layout "mailer"

  # The mail is made by now, so this is the talk with the mail server alone.
  around_deliver ->(_, deliver) { Deadline.enforce(&deliver) }
end
