module SourcesHelper
  def kind_options
    Source::Kind::ALL.map { |kind| [ kind.title, kind.key ] }
  end

  # A check whose secret comes with the check of the URL is only for a source that answers that.
  def signature_check_options(source)
    kinds = Source::Kind.signing.reject { |kind| kind.brings_secret? && [ source.sender, source.checker ].exclude?(kind) }

    [ [ "Off: only the URL", "" ], *kinds.map { |kind| [ kind.check, kind.key ] } ]
  end

  def keep_options
    Source::Rotation::KEEPS.map { |key, time| [ time ? "Works for #{time.inspect} more" : "Stops now", key ] }
  end

  # What a person does first on the page of a source, or nil when nothing there waits for them. Its button is the one to press.
  def source_lead(source, last_event:, refusal:)
    if source.admits == :nothing && !source.checker.brings_secret? then :save_secret
    elsif refusal&.passing.to_i.positive? then :let_in
    elsif refusal && other_sender(source) && source.last_from_sender.nil? then :change_kind
    elsif last_event.nil? then :copy_url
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
    return source.sender.setup if source.sender&.setup

    [ "Send JSON, form fields or plain text to this URL with POST.", *("The first webhook that postie accepts tells it what sends to this source." if source.sender.nil?) ].join(" ")
  end

  # What to expect on the page of a source without an event.
  def what_comes_next_at(source)
    if source.watch then "The next new item at the URL becomes an event."
    elsif source.admits == :nothing then "The first webhook after postie has the secret shows up here by itself."
    else "The next webhook shows up here by itself. A sample is an event like any other, so the connections of this source send it on."
    end
  end

  # What keeps strangers out.
  def signature_check_in_words(source)
    case source.admits
    when :anything then "Anyone who has the URL can send events, so keep it secret."
    when :nothing then [ "postie answers 401 to every webhook until it has the secret, and keeps the request.", *(source.checker.secret_advice if source.checker.brings_secret?) ].join(" ")
    when :signed then safe_join([ "postie answers 401 to a webhook whose ", tag.code(source.checker.signature.header), " does not match. It makes no event, and keeps the request for 7 days." ])
    end
  end

  def signing_secret_hint(source)
    [
      ("When the sender has a secret already, paste it here. It replaces the one that postie made." if source.signing_secret_made?),
      ("postie has one, and does not show it again. Paste another one to replace it." if source.signing_secret && !source.signing_secret_made?),
      (source.checker.secret_hint if source.checker.makes_secret?)
    ].compact.join(" ").presence
  end

  def old_credential_in_words(old_one)
    count, last_at = old_one.uses

    safe_join [ "Works until ", until_time(old_one.works_until), ". ", *(count.positive? ? [ "#{pluralize count, "event"} came by it, the last one ", time_ago(last_at), "." ] : "Nothing came by it yet.") ]
  end

  # What a person loses with another choice, before they make it.
  def signature_check_warning(source)
    return unless source.checker

    unsigned = source.refused_requests.kept.unsigned.count
    safe_join([
      ("Another choice, also Off, drops the secret for good." if source.signing_secret),
      ("Off lets in #{unsigned == 1 ? "the request" : "all #{unsigned} requests"} that the check refused, even when forged." if unsigned.positive?)
    ].compact, " ").presence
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
    if source.watch then { label: "Send the newest item", href: watch_newest_item_path(source.watch), method: :post }
    elsif source.sender then { label: "Send a sample", href: source_samples_path(source), method: :post }
    end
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

  # Why postie refused it, and what to do about that for as long as its source has no secret.
  def refusal_in_words(refused_request)
    source = refused_request.source

    [ refused_request.reason, *(source.checker.secret_advice if refused_request.status == 401 && source.admits == :nothing) ].join(" ")
  end

  # What to do about it, where its reason does not say that.
  def refusal_advice(refused_request)
    return "It was a check of the URL, not a webhook." if refused_request.check_of

    case refused_request.status
    when 401
      checker = refused_request.source.checker
      checker&.brings_secret? ? checker.secret_advice : "If the sender signs with a secret of its own, paste it in the signature check."
    when 413 then "postie keeps only the headers of a body this large."
    when 415 then "Ask the sender for JSON, form fields or plain text."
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
