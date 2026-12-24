module EventsHelper
  # A request that a person let in came before its event was made. Lists do not load when.
  def received_at(record)
    shown_time (record.refused_at if record.has_attribute?(:refused_at)) || record.created_at, :date_and_second
  end

  # The end of a sentence about a source without an event. An older one can have had some.
  def so_far(source)
    source.created_at.before?(Event::KEPT_FOR.ago) ? "in the last #{Event::KEPT_FOR.inspect}" : "yet"
  end

  # JSON::Fragment keeps a number as it was sent, such as 10.00.
  def pretty_payload(event)
    return pretty_start(event.shown_start) unless event.shown_whole?

    JSON.pretty_generate(JSON.parse(event.shown_body, allow_duplicate_key: true, decimal_class: JSON::Fragment))
  rescue JSON::NestingError
    event.shown_body
  end

  # The start of a JSON document, which no parser takes, with the line breaks that pretty_generate gives a whole one.
  def pretty_start(json)
    depth = 0

    json.gsub(/"(?:[^"\\]|\\.)*"?|\s+|\[\s*\]|\{\s*\}|[\[\]{},:]/m) do |token|
      case token[0]
      when '"' then token
      when "[", "{" then token.size > 1 ? token.gsub(/\s/, "") : "#{token}\n#{"  " * (depth += 1)}"
      when "]", "}" then "\n#{"  " * (depth -= 1)}#{token}"
      when "," then ",\n#{"  " * depth}"
      when ":" then ": "
      end
    end
  end

  # The wire as the person left it, with its filters.
  def back_to_wire_path
    wire, query = request.referer.to_s.split("?", 2)

    wire == root_url && query ? "#{root_path}?#{query}#events" : root_path
  end

  def pretty_json(json)
    Webhook::Reading.new("json", json).json? ? JSON.pretty_generate(JSON.parse(json)) : json
  rescue JSON::ParserError
    json
  end

  # Attempts from before postie kept the line and the headers have neither.
  def request_head(attempt)
    [ attempt.request_line, *attempt.request_headers.map { |name, value| "#{name}: #{value}" } ].join("\n")
  end

  # What a person decided about a delivery, or nil.
  def decision_in_words(delivery)
    by = ->(user) { user&.name || "Someone who is not here any more" }

    if delivery.dismissed?
      return "Its sender sent the event again, and that copy counts instead." unless delivery.dismissed_by

      safe_join [ by[delivery.dismissed_by], " said at ", clock(delivery.dismissed_at), " that nobody needs it." ]
    elsif delivery.resend_of_id
      safe_join [ by[delivery.resent_by], " sent the event a second time at ", clock(delivery.resent_at), ", after it had arrived." ]
    elsif delivery.resent_at
      safe_join [ by[delivery.resent_by], " sent it again at ", clock(delivery.resent_at), "." ]
    elsif delivery.failed? && delivery.answer_lost?
      lost_answer_in_words(delivery.destination)
    end
  end

  def attempt_title(attempt)
    safe_join [
      shown_time(attempt.sent_at, :date_and_second, class: "disclosure-note"),
      tag.span(attempt.error || "#{attempt.delivery.connection.destination.who.upcase_first} answered #{attempt.response_code}"),
      tag.span(milliseconds(attempt.duration), class: "disclosure-note")
    ], " "
  end
end
