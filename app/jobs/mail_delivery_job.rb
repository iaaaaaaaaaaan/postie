class MailDeliveryJob < ActionMailer::MailDeliveryJob
  retry_on SystemCallError, SocketError, Timeout::Error, IOError, Net::SMTPServerBusy, wait: :polynomially_longer, attempts: 8
end
