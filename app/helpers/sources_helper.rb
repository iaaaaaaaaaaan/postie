module SourcesHelper
  def kind_options
    Source::Kind::ALL.map { |kind| [ kind.title, kind.key ] }
  end

  def signature_check_options
    [ [ "Off: only the URL", "" ], *Source::Kind.signing.map { |kind| [ kind.signature_title, kind.key ] } ]
  end

  def keep_options
    Source::Rotation::KEEPS.map { |key, time| [ time ? "Works for #{time.inspect} more" : "Stops now", key ] }
  end

  # What a person does first on the page of a source, or nil when nothing there waits for them. Its button is the one to press.
  def source_lead(source, refusal:)
    if refusal&.passing.to_i.positive? then :let_in
    elsif refusal && other_sender(source) && source.last_from_sender.nil? then :change_kind
    elsif source.last_from_sender.nil? then :copy_url
    elsif source.signing_secret_made? && !source.sender_has_secret? then :copy_secret
    end
  end

  # Another service that seems to check the URL, or nil. A link checker can look like one.
  def other_sender(source)
    check = source.refused_requests.kept.newest_first.limit(5).pluck(:check_of).compact.first
    Source::Kind.find(check).then { it unless it == source.sender }
  end

  def last_event_in_words(source, last_event)
    return "No event #{so_far source}" unless last_event

    safe_join [ "Last event ", time_ago(last_event.created_at) ]
  end

  # What to set at the sender of a source, or what to send to it.
  def how_to_send(source)
    if form = source.sender&.form
      return safe_join [ source.sender.setup, " Paste this URL as the #{form.url}#{", and the signing secret as the #{form.secret}" if source.signing_secret_made?}. ", events_to_select(form) ]
    end
    return source.sender.setup if source.sender&.setup

    [ "Send JSON, form fields or plain text to this URL with POST.", *("The first webhook that postie accepts tells it what sends to this source." if source.sender.nil?) ].join(" ")
  end

  def events_to_select(form)
    safe_join [ "Either content type works. For the events, choose ", tag.strong(form.choice), " and select #{form.events.to_sentence(last_word_connector: " and ")}." ]
  end

  # What keeps strangers out.
  def signature_check_in_words(source)
    unless source.checker
      return [ "Anyone who has the URL can send events, so keep it secret.", (when_check_starts(source) if source.secret_waits?) ].compact.join(" ")
    end

    safe_join [ "postie answers 401 to a webhook whose ", tag.code(source.checker.signature.header), " does not match. It makes no event, and keeps the request for 7 days." ]
  end

  # Until the check starts, postie takes a webhook with a wrong signature as it takes one without.
  def when_check_starts(source)
    if source.signed_with_another?
      "The last webhook was signed with another secret, so the check has not started. Copy the secret below to #{source.signer.title} again."
    else
      "The check starts by itself with the first webhook that is signed with the secret below."
    end
  end

  # What a person has to know after a change of the sender that took the check along, or nil.
  def check_gone(source)
    "postie checks no signatures now, because that check was for another service." if source.saved_change_to_signature_check?
  end

  # What to do with the secret that postie made.
  def where_the_secret_goes(checker)
    return checker.secret_hint unless checker.guide

    safe_join [ checker.secret_hint, " See ", guide_to(checker), "." ]
  end

  def guide_to(checker) = link_to(checker.signature_title, checker.guide, target: "_blank", rel: "noreferrer")

  def signing_secret_hint(source)
    if source.signing_secret_made? then "When the sender has a secret already, paste it here. It replaces the one that postie made."
    else "postie has one, and does not show it again. Paste another one to replace it."
    end
  end

  def old_credential_in_words(old_one)
    count, last_at = old_one.uses

    safe_join [ "Works until ", until_time(old_one.works_until), ". ", *(count.positive? ? [ "#{pluralize count, "event"} came by it, the last one ", time_ago(last_at), "." ] : "Nothing came by it yet.") ]
  end

  # What a person loses with another choice, before they make it.
  def signature_check_warning(source)
    return "Off drops the signing secret, so the check does not start by itself." if source.secret_waits?
    return unless source.checker

    unsigned = source.refused_requests.kept.unsigned.count
    safe_join([
      "Another choice, also Off, drops the secret for good.",
      ("Off lets in #{unsigned == 1 ? "the request" : "all #{unsigned} requests"} that the check refused, even when forged." if unsigned.positive?)
    ].compact, " ")
  end

  # The question of the first step again, for a person who picked the wrong service.
  def sender_control(source)
    sender = source.sender unless source.sender == Source::Kind::GENERIC
    others = Source::Kind::ALL.excluding(Source::Kind::GENERIC, sender).map { [ it.title, it.key ] }
    others << [ "Something else", "" ] if sender

    render "ui/menu", inline: true, title: sender ? "Not #{sender.title}? Pick another service" : "Pick the service",
      items: others.map { |label, kind| { label:, href: source_kind_path(source, source: { kind: }), method: :patch } }
  end

  # One more event to try a connection with. A source that does not know its sender yet has a menu of the samples of all.
  def another_event_control(source, **options)
    if press = one_more_event(source)
      ui_button press[:label], **press.except(:label), **options
    else
      items = Source::Kind::ALL.map { |kind| { label: kind.sample.name, href: source_samples_path(source, kind: kind.key), method: :post } }
      render "ui/menu", title: "Send a sample", align: :end, items:
    end
  end

  # The one press that makes an event, or nil where a person picks a service for it first.
  def one_more_event(source)
    { label: "Send a sample", href: source_samples_path(source), method: :post } if source.sender
  end

  def refused_request_status(refused_request)
    refused_request.passes? ? :passes : :fails
  end

  def url_check_status(url_check)
    return :confirming if url_check.confirm_url

    url_check.passed? ? :passed : :failed
  end

  # What came of the last check of the URL, and when that was.
  def last_url_check(url_check)
    safe_join [ url_check.note, " The check came ", time_ago(url_check.created_at), ", and postie answered #{url_check.status}." ]
  end

  # What to do about it, where its reason does not say that.
  def refusal_advice(refused_request)
    return "It was a check of the URL, not a webhook." if refused_request.check_of

    case refused_request.status
    when 401 then signature_advice(refused_request)
    when 413 then "postie keeps only the headers of a body this large."
    when 415 then "Ask the sender for JSON, form fields or plain text."
    end
  end

  def signature_advice(refused_request)
    checker = refused_request.source.checker

    if refused_request.reason == Source::Intake::MISMATCH then "If the sender signs with a secret of its own, paste it in the signature check."
    elsif checker&.guide && checker.signature.missing_from(refused_request.headers)
      safe_join [ "The sender may not follow ", guide_to(checker), ". If it does not, turn the signature check off." ]
    elsif checker&.form then "If it came from another repository, give that repository the signing secret too."
    end
  end

  READINGS = {
    "form" => "It came as form fields. postie read each one into the payload, and a name that came more than once into a list.",
    "payload" => "It came as a form with JSON in its payload field. postie read that JSON.",
    "text" => "It came as plain text. postie read it as one string."
  }.freeze

  def request_line(request)
    "#{request.request_method}#{" ?#{request.query_string}" if request.query_string.present?}"
  end
end
