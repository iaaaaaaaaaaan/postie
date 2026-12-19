module MailboxesHelper
  def inbound_mail_domain
    Rails.configuration.x.inbound_mail.domain
  end

  # Where the mail service or the mail server gives its mail to postie.
  def inbound_mail_ingress_url
    public_send(:"rails_#{ActionMailbox.ingress}_inbound_emails_url")
  end

  def mailbox_badge(source)
    if source.mail_address.nil?
      ui_badge "Gets no mail", tone: :danger, icon: :x_circle
    elsif source.last_mail_at
      ui_badge "Works", tone: :success, icon: :check_circle
    else
      ui_badge "No mail yet", tone: :neutral, icon: :clock
    end
  end

  def refused_thing(source)
    source.mail? ? "mail" : "request"
  end
end
