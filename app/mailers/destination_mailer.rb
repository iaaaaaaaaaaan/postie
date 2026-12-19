# The mails of Destination::Mail, which are plain text, so nothing in them is ever markup.
class DestinationMailer < ApplicationMailer
  # A try keeps the id of the mail, so a mailbox can tell a repeat. A follow-up answers the first mail of its thread and
  # keeps its subject, since mail programs need both to show a thread. Its own subject goes over its text.
  def notification(to:, subject:, text:, id:, root: nil)
    first, title = root&.values_at("message_id", "subject")
    text = "#{subject}\n\n#{text}" if title && !text.squish.start_with?(subject.delete_suffix("…"))

    mail to:, subject: title ? "Re: #{title}" : subject, message_id: "<#{id}@#{default_url_options[:host]}>",
      in_reply_to: ("<#{first}>" if first), references: ("<#{first}>" if first), "Auto-Submitted": "auto-generated",
      body: text, content_type: "text/plain", delivery_method_options: { return_response: true }
  end
end
