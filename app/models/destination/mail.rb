# One address, through the SMTP server that postie sends all its mail with. What it answers is about taking the mail:
# an address that does not exist comes back later, as a mail to the sender.
#
# Each SMTP server sets its own limit, and answers with a 4xx code when postie is to come again later.
class Destination::Mail < Destination
  setup :address, as: :email, label: "To", placeholder: "team@example.com",
    hint: "One address. The address of a list reaches everyone on it."

  validates :address, format: { with: URI::MailTo::EMAIL_REGEXP }

  OFF = "postie cannot send mail yet. Whoever runs this server turns it on with SMTP_ADDRESS."

  def self.title = "Mail"
  def self.who = "the mail server"
  def self.taken = "accepted"
  def self.threads? = true
  def self.obstacle = (OFF unless ActionMailer::Base.perform_deliveries)
  def self.sign_in = "Whoever runs this server gives postie one that works, with smtp.user_name and smtp.password in its " \
    "credentials and SMTP_AUTHENTICATION in its variables, and starts postie again."

  def deliver(message)
    raise Destination::Unready, OFF if self.class.obstacle
    mail = mail_for(message)

    begin
      answer = mail.deliver_now!
      code, body = answer.respond_to?(:status) ? [ answer.status.to_i, answer.string ] : [ 250, "Taken by #{mail.delivery_method.class.name}" ]
      Destination::Delivered.new(exchange(mail, response_code: code, response_body: clean(body)), { message_id: mail.message_id, subject: mail.subject })
    rescue Net::SMTPServerBusy, Net::SMTPAuthenticationError, Net::SMTPFatalError, Net::SMTPSyntaxError, Net::SMTPUnknownError => error
      exchange = refused(mail, error) # A refused sign-in is the same error for 454 and for 535, so the code decides.
      exchange.response_code.in?(400..499) ? Destination::Retry.new(exchange, nil) : Destination::Rejected.new(exchange)
    rescue Timeout::Error
      Destination::Retry.new(exchange(mail, error: "The mail server did not answer in time."), nil)
    rescue SystemCallError, SocketError, IOError => error
      Destination::Retry.new(unsent(mail, error), nil)
    rescue => error
      Destination::Rejected.new(unsent(mail, error))
    end
  end

  def preview(message)
    shown mail_for(message)
  end

  def explain(code, body = nil)
    meaning =
      case code
      when 200..299 then "It passes the mail on from here. If nobody has the address, the mail comes back later to the sender."
      when 400..499 then "It cannot take this mail right now."
      when 530, 534, 535, 538 then "It refused postie's sign-in. Whoever runs this server checks the SMTP user and password."
      else "It refused this mail for good."
      end

    "The mail server answered #{code}. #{meaning}"
  end

  private
    def mail_for(message)
      subject, text = message.payload.values_at("subject", "text").map { it.to_s.delete("\0") }
      raise Destination::Unsendable, "The text is empty." if text.blank?

      DestinationMailer.notification(to: address, subject: subject.squish, text:, id: message.id, root: message.conversation&.root)
    end

    def shown(mail)
      headers = { from: mail.from, subject: mail.subject, "message-id": mail.message_id, "in-reply-to": mail.in_reply_to }.compact

      { request_line: "To: #{address}", request_headers: headers.transform_values { Array(it).join(", ") }.stringify_keys, request_body: mail.body.decoded.force_encoding(Encoding::UTF_8) }
    end

    def exchange(mail, response_code: nil, response_body: nil, error: nil)
      Destination::Exchange.new(**shown(mail), response_code:, response_body:, error:)
    end

    def refused(mail, error)
      exchange(mail, response_code: error.message[/\A\d{3}/]&.to_i || 500, response_body: clean(error.message))
    end

    def fault(code, _)
      case code
      when 530, 534, 535, 538 then :credential
      when 552 then :message # it is too large
      else :setup
      end
    end

    # An SMTP server says in its own words what its code means.
    def status_line(exchange)
      exchange.response_body.squish.truncate(200)
    end

    def unsent(mail, error)
      exchange(mail, error: clean("The connection to the mail server failed. #{error.message}").squish.truncate(300))
    end

    def clean(text)
      text.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0")
    end
end
