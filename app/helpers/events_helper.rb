module EventsHelper
  # A request that a person let in came before its event was made. Lists do not load when.
  def received_at(record)
    shown_time came_at(record), :date_and_second
  end

  # What the wire calls it, and postie's own word for one without a name as a title has it.
  def event_title(event)
    event.summary.title.sub(/\Aevent\z/, "Event")
  end

  # Where an event came from, when, how large it was and which one it is.
  def event_facts(event)
    [
      link_to(event.source.name, source_path(event.source)),
      dated(came_at(event)),
      number_to_human_size(event.size),
      "Event #{event.id}",
      *("A sample" if event.sample?)
    ]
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

  # The event that this one repeats, and the way to it for as long as postie has it.
  def original_of(event)
    name = "event #{event.repeat_of_id}"

    Event.exists?(event.repeat_of_id) ? link_to(name, event_path(event.repeat_of_id)) : "#{name}, which is gone"
  end

  # The first delivery that a person can end, and what they press first for that. Its button is the one to press now.
  def lead_among(deliveries)
    deliveries.lazy.select(&:failed?).filter_map { |delivery| (press = delivery.cause ? delivery.cause.first_press : :send) && [ delivery, press ] }.first
  end

  # What became of a delivery, in the order in which it happened: what a person did comes first when postie sent it again
  # after that, and last when it ended with that. Nil when its state and its tries say all.
  def delivery_story(delivery)
    error = sentence(delivery.last_error) if delivery.last_error
    ends = [ error, (delivery_in_words(delivery) unless delivery.going_again?) ], (decision_in_words(delivery) unless told_in_tries?(delivery))
    ends.reverse! if delivery.resent_at && !delivery.dismissed?

    safe_join(ends.flatten.compact, " ").presence
  end

  # The reason of a refusal is in its try, and the row has no words of its own. Any that came in with a press would push the
  # tries down, so who sent it again stands with its next try.
  def told_in_tries?(delivery)
    !delivery.dismissed? && delivery.cause&.refusal? && (delivery.going_again? || delivery.first_try_again.present?)
  end

  # The tries of a delivery, with those that got the same answer from one place one after the other together, and who sent it
  # again with the first of the tries since then.
  def tries_by_answer(delivery)
    again = delivery.first_try_again if told_in_tries?(delivery)
    since = false

    delivery.attempts.chunk { |attempt| [ attempt.answer, attempt.destination_id, since ||= attempt == again ] }.map do |_, tries|
      [ tries, (sent_again_by(delivery, again) if tries.first == again) ]
    end
  end

  # What a person decided about a delivery, or nil.
  def decision_in_words(delivery)
    if delivery.dismissed?
      return "Its sender sent the event again, and that copy counts instead." unless delivery.dismissed_by

      safe_join [ who_did(delivery.dismissed_by), " marked it as not needed at ", clock(delivery.dismissed_at), "." ]
    elsif delivery.going_again?
      # In as many lines as the failure had, also on a phone, or the tries below would move. Who did it comes after the next one.
      safe_join [ "Sent again at ", clock(delivery.resent_at), ".", *(" #{lost_answer_in_words(delivery.answer_lost_at, delivery.target)}" if delivery.answer_lost_at) ]
    elsif delivery.resend_of_id
      safe_join [ who_did(delivery.resent_by), " sent the event once more at ", clock(delivery.resent_at), ", after it had arrived." ]
    elsif delivery.resent_at
      safe_join [ who_did(delivery.resent_by), " sent it again at ", clock(delivery.resent_at), "." ]
    elsif delivery.failed? && delivery.answer_lost_at
      lost_answer_in_words(delivery.answer_lost_at, delivery.target)
    end
  end

  # A try of the day of its event has no date, because the page says that day above it. With one of another day, the line is
  # still short enough for a phone. It says who answered and with what, and the box of the answer has all of that.
  def attempt_title(attempt, event, note: nil)
    safe_join [
      shown_time(attempt.sent_at, same_day?(attempt.sent_at, came_at(event)) ? :second : :day_and_second, class: "note"),
      tag.span(attempt.error || "#{attempt.destination.who.upcase_first} answered #{attempt.response_code}"),
      tag.span(milliseconds(attempt.duration), class: "note"),
      *where_else(attempt),
      *(tag.span(note) if note)
    ], " "
  end

  # Where a try went before somebody moved the connection, or nil when that is where the row of its delivery says.
  def where_else(attempt)
    tag.span "at\u00A0#{attempt.destination.name}" if attempt.destination != attempt.delivery.place
  end

  # The answer in full, such as 404 Not Found, and what it means, or nil. A destination says both, after who answered.
  def answer_and_meaning(attempt)
    answer, _, meaning = attempt.destination.explain(attempt.response_code, attempt.response_body).partition(/\.(?:\s|\z)/)

    [ answer[/ answered (.+)/, 1], (meaning.presence unless attempt.error) ]
  end

  private
    def who_did(user) = user&.name || "Someone who is not here any more"

    # With when, if the try had to wait.
    def sent_again_by(delivery, attempt)
      by = who_did(delivery.resent_by).then { delivery.resent_by ? it : it.downcase_first }

      safe_join [ "sent again by ", by, *([ " at ", clock(delivery.resent_at) ] if attempt.sent_at - delivery.resent_at > 1.minute) ]
    end

    def came_at(record)
      (record.refused_at if record.has_attribute?(:refused_at)) || record.created_at
    end
end
