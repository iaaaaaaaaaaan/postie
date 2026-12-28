module SourcesHelper
  SEND_ANYTHING = "Send JSON, form fields or plain text to this URL with POST."
  KEEP_URL_SECRET = "Anyone who has the URL can send events, so keep it secret."

  def kind_options
    Source::Kind::ALL.map { |kind| [ kind.title, kind.key ] }
  end

  def signature_check_options
    checks = Source::Kind.signing.map { |kind| [ kind.signature_title, kind.key ] }
    [ [ "Off: only the URL", "" ], *checks ]
  end

  def keep_options
    Source::Rotation::KEEPS.map do |key, time|
      [ time ? "Works for #{time.inspect} more" : "Stops now", key ]
    end
  end

  def last_event_in_words(source, last_event)
    if last_event
      safe_join [ "Last event ", time_ago(last_event.created_at) ]
    else
      "No event #{so_far source}"
    end
  end

  def no_events_in_words(source)
    "None #{so_far source}. The next webhook shows up here by itself. A sample is an event like any other, " \
      "so the connections of this source send it on."
  end

  def how_to_send(source)
    kind = source.sender

    if kind.nil?
      "#{SEND_ANYTHING} The first webhook that postie accepts tells it what sends to this source."
    elsif kind.form
      safe_join [ kind.setup, where_to_paste(source), events_to_select(kind.form) ], " "
    elsif kind.setup
      kind.setup
    else
      SEND_ANYTHING
    end
  end

  def events_to_select(form)
    events = form.events.to_sentence(last_word_connector: " and ")

    safe_join [
      "Either content type works. For the events, choose ", tag.strong(form.choice), " and select #{events}."
    ]
  end

  def signature_check_in_words(source)
    if source.checks_certificate?
      certificate_check_in_words(source)
    elsif source.checker
      safe_join [
        "postie answers 401 to a webhook whose ", tag.code(source.checker.signature.header), " does not match. ",
        "It makes no event, and keeps the request for 7 days."
      ]
    elsif source.signed_with_another?
      "#{KEEP_URL_SECRET} The last webhook was signed with another secret, so the check has not started. " \
        "Copy the secret below to #{source.signer.title} again."
    elsif source.secret_waits?
      "#{KEEP_URL_SECRET} The check starts by itself with the first webhook that is signed with the secret below."
    else
      KEEP_URL_SECRET
    end
  end

  def check_gone(source)
    if source.saved_change_to_signature_check?
      "postie checks no signatures now, because that check was for another service."
    end
  end

  def signature_check_warning(source)
    if source.secret_waits?
      "Off drops the signing secret, so the check does not start by itself."
    elsif source.checker
      [ "Another choice, also Off, drops the secret for good.", let_in_by_off(source) ].compact.join(" ")
    end
  end

  def where_the_secret_goes(checker)
    if checker.guide
      safe_join [ checker.secret_hint, " See ", guide_to(checker), "." ]
    else
      checker.secret_hint
    end
  end

  def signing_secret_hint(source)
    if source.signing_secret_made_at?
      "When the sender has a secret already, paste it here. It replaces the one that postie made."
    else
      "postie has one, and does not show it again. Paste another one to replace it."
    end
  end

  def old_credential_in_words(old_credential)
    safe_join [ "Works until ", until_time(old_credential.works_until), ". ", uses_in_words(old_credential) ]
  end

  def url_checks_title(kind, earlier_checks)
    how = "How #{kind.title} checks it" if kind&.url_check_hint
    earlier = pluralize(earlier_checks.size, "earlier check") if earlier_checks.any?

    [ how, earlier ].compact.join(", and ")
  end

  def url_check_status(url_check)
    if url_check.confirm_url
      :confirming
    elsif url_check.passed?
      :passed
    else
      :failed
    end
  end

  def last_url_check(url_check)
    safe_join [
      url_check.note, " The check came ", time_ago(url_check.created_at), ", and postie answered #{url_check.status}."
    ]
  end

  def time_of_check(url_check)
    format = today?(url_check.created_at) ? :second : :day_and_second
    shown_time url_check.created_at, format, class: "note mono line-time"
  end

  def earlier_check_in_words(url_check)
    "#{url_check.sender.title}: #{url_check.request_method}, answered #{url_check.status}. #{url_check.note}"
  end

  def sender_control(source)
    services = Source::Kind.services.excluding(source.sender).map { |kind| [ kind.title, kind.key ] }

    if source.sender.in?(Source::Kind.services)
      title = "Not #{source.sender.title}? Pick another service"
      services << [ "Something else", "" ]
    else
      title = "Pick the service"
    end

    items = services.map do |label, kind|
      { label:, href: source_kind_path(source, source: { kind: }), method: :patch }
    end
    render "ui/menu", inline: true, title:, items:
  end

  def one_more_event(source)
    { label: "Send a sample", href: source_samples_path(source), method: :post } if source.sender
  end

  def another_event_control(source, **options)
    press = one_more_event(source)

    if press
      ui_button press[:label], **press.except(:label), **options
    else
      samples = Source::Kind::ALL.map do |kind|
        { label: kind.sample.name, href: source_samples_path(source, kind: kind.key), method: :post }
      end
      render "ui/menu", title: "Send a sample", align: :end, items: samples
    end
  end

  def request_line(request_method, query_string)
    query = "?#{query_string}" if query_string.present?
    [ request_method, query ].compact.join(" ")
  end

  private
    def certificate_check_in_words(source)
      if source.aws_account
        "Only the AWS account #{source.aws_account} can send to the URL. postie answers 403 to another account, " \
          "and 401 to a message that #{source.sender.title} did not sign. It makes no event, " \
          "and keeps the request for 7 days."
      else
        "The AWS account of the first message is the only one that can send from then on, so keep the URL secret " \
          "until it has come. postie answers 401 to a message that #{source.sender.title} did not sign. " \
          "It makes no event, and keeps the request for 7 days."
      end
    end

    def where_to_paste(source)
      form = source.sender.form

      if source.signing_secret_made_at?
        "Paste this URL as the #{form.url}, and the signing secret as the #{form.secret}."
      else
        "Paste this URL as the #{form.url}."
      end
    end

    def let_in_by_off(source)
      refused = source.refused_requests.unsigned.count

      if refused == 1
        "Off lets in the request that the check refused, even when forged."
      elsif refused.positive?
        "Off lets in all #{refused} requests that the check refused, even when forged."
      end
    end

    def guide_to(checker)
      link_to checker.signature_title, checker.guide, target: "_blank", rel: "noreferrer"
    end

    def uses_in_words(old_credential)
      count, last_at = old_credential.uses

      if count.positive?
        safe_join [ "#{pluralize count, "event"} came by it, the last one ", time_ago(last_at), "." ]
      else
        "Nothing came by it #{so_far old_credential}."
      end
    end
end
