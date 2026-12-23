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

  # What a person loses with another choice, before they make it.
  def signature_check_warning(source)
    return unless source.checker

    unsigned = source.refused_requests.kept.unsigned.count
    safe_join([
      ("Another choice drops the secret for good, and so does turning the check off and on again." if source.signing_secret),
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

  def sample_control(source)
    if source.sender
      ui_button "Send a sample", href: source_samples_path(source), method: :post
    else
      items = Source::Kind::ALL.map { |kind| { label: kind.sample.name, href: source_samples_path(source, kind: kind.key), method: :post } }
      render "ui/menu", title: "Send a sample", align: :end, items:
    end
  end

  # One more event to try a connection with.
  def another_event_control(source)
    source.watch ? ui_button("Send the newest item", href: watch_newest_item_path(source.watch), method: :post) : sample_control(source)
  end

  def refused_request_badge(refused_request)
    refused_request.passes? ? ui_badge("Passes", tone: :success, icon: :check_circle) : ui_badge("Fails", tone: :danger, icon: :x_circle)
  end

  def url_check_badge(url_check)
    if url_check.confirm_url
      ui_badge "Waits", tone: :neutral, icon: :clock
    elsif url_check.passed?
      ui_badge "Passed", tone: :success, icon: :check_circle
    else
      ui_badge "Failed", tone: :danger, icon: :x_circle
    end
  end

  def refusal_advice(refused_request)
    return "It was a check of the URL, not a webhook." if refused_request.check_of

    case refused_request.status
    when 400 then "The body is not one that postie can read."
    when 401
      checker = refused_request.source.checker
      checker&.brings_secret? ? checker.secret_advice : "If the sender signs with a secret of its own, paste it in the signature check."
    when 405 then "The sender must send with POST."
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
