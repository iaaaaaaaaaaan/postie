class ApplicationMailer < ActionMailer::Base
  self.delivery_job = MailDeliveryJob
  layout "mailer"

  # So that a source that gets its events by mail knows a mail of postie, and does not send it around in a circle.
  default "X-Loop": -> { self.class.host }

  # The mail is made by now, so this is the talk with the mail server alone.
  around_deliver ->(_, deliver) { Deadline.enforce(&deliver) }

  def self.host
    default_url_options[:host]
  end
end
