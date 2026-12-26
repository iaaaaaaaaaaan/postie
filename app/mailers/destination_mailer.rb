# The mails of Destination::Mail, which are plain text, so nothing in them is ever markup.
class DestinationMailer < ApplicationMailer
  # A try keeps the id of the mail, so a mailbox can tell a repeat.
  def notification(to:, subject:, text:, id:)
    mail to:, subject:, message_id: "<#{id}@#{default_url_options[:host]}>", "Auto-Submitted": "auto-generated",
      body: text, content_type: "text/plain", delivery_method_options: { return_response: true }
  end
end
