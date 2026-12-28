class MailDeliveryJob < ActionMailer::MailDeliveryJob
  # Of a mail server that can take the mail a while later.
  PASSING = [ SystemCallError, SocketError, Timeout::Error, IOError, Net::SMTPServerBusy ]

  retry_on(*PASSING, wait: :polynomially_longer, attempts: 8)
end
