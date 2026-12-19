class ApplicationMailer < ActionMailer::Base
  self.delivery_job = MailDeliveryJob
  layout "mailer"
  # So that a source that gets its events by mail knows a mail of postie, and does not send it around in a circle.
  default "X-Loop": -> { self.class.host }

  def self.host
    default_url_options[:host]
  end
end
