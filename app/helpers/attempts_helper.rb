module AttemptsHelper
  def attempt_title(attempt, event, note: nil)
    format = same_day?(attempt.sent_at, event.came_at) ? :second : :day_and_second

    safe_join [
      shown_time(attempt.sent_at, format, class: "note"),
      tag.span(attempt.error || "#{attempt.destination.who.upcase_first} answered #{attempt.response_code}"),
      tag.span(milliseconds(attempt.duration), class: "note"),
      where_else(attempt),
      (tag.span(note) if note)
    ].compact, " "
  end

  def earlier_tries_title(attempts, note: nil)
    result = attempts.last.error ? "error" : "answer"

    safe_join [
      tag.span("#{attempts.size} earlier tries, the same #{result}"),
      where_else(attempts.last),
      (tag.span(note) if note)
    ].compact, " "
  end

  def request_head(attempt)
    headers = attempt.request_headers.map { |name, value| "#{name}: #{value}" }
    [ attempt.request_line, *headers ].join("\n")
  end

  def pretty_json(text)
    if Webhook::Reading.new("json", text).json?
      JSON.pretty_generate(JSON.parse(text, decimal_class: JSON::Fragment))
    else
      text
    end
  rescue JSON::ParserError
    text
  end

  private
    def where_else(attempt)
      tag.span "at\u00A0#{attempt.destination.name}" if attempt.destination != attempt.delivery.place
    end
end
