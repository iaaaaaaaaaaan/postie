module EventsHelper
  def received_at(event)
    time_tag event.created_at, event.created_at.to_fs(:db)
  end

  # JSON::Fragment keeps a number as it was sent, such as 10.00.
  def pretty_payload(event)
    JSON.pretty_generate(event.payload(decimal_class: JSON::Fragment))
  rescue JSON::NestingError
    event.body
  end

  def pretty_json(json)
    JSON.pretty_generate(JSON.parse(json))
  rescue JSON::ParserError
    json
  end

  # Attempts from before postie kept the line and the headers have neither.
  def request_head(attempt)
    [ attempt.request_line, *attempt.request_headers.map { |name, value| "#{name}: #{value}" } ].join("\n")
  end

  def attempt_title(attempt)
    safe_join [
      time_tag(attempt.sent_at, attempt.sent_at.to_fs(:db), class: "disclosure-note"),
      tag.span(attempt.error || "#{attempt.delivery.connection.destination.who.upcase_first} answered #{attempt.response_code}"),
      tag.span(attempt.duration < 1000 ? "#{attempt.duration} ms" : "#{(attempt.duration / 1000.0).round(1)} s", class: "disclosure-note")
    ], " "
  end
end
