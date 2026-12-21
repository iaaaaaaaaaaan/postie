# Mails as a mail server hands them to postie.
module MailTestHelper
  private
    def mail_source(name: "Device alerts")
      Source.create!(name:, kind: "mail")
    end

    # A mail as text. A header of nil is left out.
    def mail_to(source, body = "Hello", **headers)
      { "Message-ID": "<1@mdm.example.com>", From: "Ada <ada@example.com>", To: source.mail_address, Subject: "Hello", **headers }
        .compact.map { |name, value| "#{name}: #{value}\r\n".b }.join + "\r\n".b + body.b
    end

    def receive(source, body = "Hello", **headers)
      InboundMail.receive(mail_to(source, body, **headers)).sole
    end
end
