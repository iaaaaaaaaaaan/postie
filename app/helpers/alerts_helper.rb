# The words for where the alerts of a project go.
module AlertsHelper
  def alerts_title
    channel = Current.project.alert_channel

    "Alerts go to #{channel ? channel.name : alerts_by_mail || "nobody"}"
  end

  def alerts_note
    channel = Current.project.alert_channel
    once = "When messages stop arriving, postie says so once, and once more when they arrive again."

    if channel && alert_readers.any?
      "#{once} If it cannot reach #{channel.name}, it mails #{names_of_alert_readers}."
    elsif channel
      "#{once} If it cannot reach #{channel.name}, nobody hears of it#{", because it cannot send mail" if mail_off?}."
    elsif alert_readers.any?
      once
    else
      "When messages stop arriving, nobody hears of it. #{way_out_of_silence}"
    end
  end

  def silence_status
    ui_status :silent, mail_off? ? "No mail server" : "No admin"
  end

  # As in "Dana Cole by mail", or nil when postie can mail nobody.
  def alerts_by_mail
    "#{names_of_alert_readers} by mail" if alert_readers.any?
  end

  def alert_choices
    channels = chats.map { |chat| choice_of_channel(chat) }
    return channels if alert_readers.none? || channels.none?

    mail = {
      label: "#{names_of_alert_readers}, by mail",
      href: alert_channel_path,
      method: :patch,
      note: (chosen_mark if Current.project.alert_channel.nil?)
    }
    [ *channels, :line, mail ]
  end

  # A sentence of an alert in a mail.
  def sentence_as_text(sentence)
    Array(sentence).map { |part| words_of_part(part) }.join
  end

  def sentence_as_html(sentence)
    parts = Array(sentence).map do |part|
      words = words_of_part(part)
      part.is_a?(Hash) && part.key?("code") ? tag.code(words) : words
    end
    safe_join parts
  end

  # On the wire, beside what failed.
  def nobody_told(problem)
    cause = problem.cause

    if cause.alerted_at.nil? && !cause.moved? && !Current.project.alerts_reach_somebody?
      link = link_to("Choose where alerts go", destinations_path(anchor: "alerts"), class: "link")
      safe_join [ "Nobody was told of this. ", link ]
    end
  end

  private
    def words_of_part(part)
      if part.is_a?(String)
        part
      elsif part.key?("time")
        time_in_mail Time.iso8601(part["time"])
      else
        part.fetch("code")
      end
    end

    def choice_of_channel(chat)
      {
        label: chat.name,
        href: alert_channel_path(destination_id: chat),
        method: :patch,
        note: (chosen_mark if chat == Current.project.alert_channel)
      }
    end

    def chosen_mark
      ui_icon(:check, label: "chosen")
    end

    def chats
      @chats ||= Current.project.destinations.staying.chats.by_name.to_a
    end

    def way_out_of_silence
      chats.any? ? "Choose a channel." : "Add a channel of Slack or Discord."
    end

    def mail_off?
      !ActionMailer::Base.perform_deliveries
    end

    def alert_readers
      @alert_readers ||= Current.project.alert_readers.includes(:user).to_a
    end

    def names_of_alert_readers
      few_names alert_readers.map { |membership| membership.user.full_name || membership.user.email_address }
    end
end
