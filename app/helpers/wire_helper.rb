module WireHelper
  HEALTHS = {
    failing: { label: "Failing", tone: :danger, icon: :x_circle },
    retrying: { label: "Retrying", tone: :warning, icon: :refresh },
    healthy: { label: "Healthy", tone: :success, icon: :check_circle },
    quiet: { label: "Quiet", tone: :neutral, icon: :clock },
    **ConnectionsHelper::HOLDS
  }.freeze

  RANGES = { "hour" => "Last hour", "6_hours" => "Last 6 hours", "day" => "Last day", "week" => "Last 7 days" }.freeze

  # A page that reads itself again on each signal of the stream.
  def live_page(stream, **options, &)
    content = safe_join([ turbo_stream_from(stream, data: { live_target: "stream" }), capture(&) ])

    tag.div(content, **options, data: { controller: "live", action: <<~ACTIONS.squish })
      turbo:before-stream-render@document->live#hear
      visibilitychange@document->live#look
      turbo:submit-start@document->live#leave
      turbo:submit-end@document->live#stay
      turbo:visit@document->live#leave
      turbo:load@document->live#arrive
      turbo:before-fetch-request@document->live#reach
      turbo:before-fetch-response@document->live#receive
      turbo:fetch-request-error@document->live#miss
      turbo:before-render@document->live#hold
      turbo:before-morph-element->live#spareElement
      turbo:before-morph-attribute->live#spareAttribute
      click->live#touch
      pointermove->live#move
      focusin->live#point
    ACTIONS
  end

  # One that a person chooses from holds still, or a line could move from under the pointer.
  def wire_page(wire, &)
    wire.choosing? ? tag.div(class: "wire", &) : live_page(:wire, class: "wire", &)
  end

  def wire_rate
    minute = Event.where(created_at: 1.minute.ago..).count

    minute.positive? ? "#{pluralize(number_with_delimiter(minute), "event")} in the last minute" : "Last event #{ago(Event.maximum(:created_at))}"
  end

  # Each kind of line draws itself with its own partial.
  def wire_line(line, chosen)
    kind = line.model_name.element

    render "wire/lines/#{kind}", kind.to_sym => line, chosen:
  end

  def line_status(event)
    if event.state
      UiHelper::STATUSES.fetch(event.state)
    elsif event.held_back?
      { label: "Repeat", tone: :neutral, icon: :copy }
    else
      { label: "Not connected", tone: :neutral, icon: :minus_circle }
    end
  end

  # The name of an event, such as payment_intent.succeeded, which a narrow line breaks between its parts.
  def breakable(name)
    safe_join name.split(/(?<=[._\/:-])(?=\w)/), tag.wbr
  end

  # What sets an event apart from its neighbors.
  def line_notes(event)
    [
      ("Let in, sent #{ago event.refused_at}" if event.let_in?),
      ("Repeat, sent anyway" if event.sent_anyway_at),
      *resent_note(event),
      ("Old URL" if event.old_url_id),
      ("Old secret" if event.old_secret_id),
      (number_to_human_size event.size if event.size > 1.megabyte)
    ].compact
  end

  # Who sent it again, and when. The page of the event says it for each delivery.
  def resent_note(event)
    last = event.deliveries.select(&:resent_at).max_by(&:resent_at) or return

    "Sent again#{" by #{last.resent_by.email_address}" if last.resent_by}, #{ago last.resent_at}"
  end

  # A filter with its field, and not a link, which would carry the other filters as they were when the page was made.
  def wire_chip(label, field, count: nil, icon: nil)
    tag.label safe_join([ field, (ui_icon(icon) if icon), tag.span(label), (tag.span(count, class: "chip-count") if count) ].compact, " "), class: "chip"
  end

  def ago(time)
    seconds = (Time.current - time).round

    seconds < 5 ? "now" : "#{span(seconds)} ago"
  end

  def span(seconds)
    case seconds.round
    when ...60 then "#{seconds.round.clamp(1..)} s"
    when ...3600 then "#{(seconds / 60.0).round} min"
    when ...86_400 then "#{(seconds / 3600.0).round} h"
    else "#{(seconds / 86_400.0).round} d"
    end
  end

  def milliseconds(duration)
    duration < 1000 ? "#{duration} ms" : "#{(duration / 1000.0).round(1)} s"
  end

  def trouble_count(trouble)
    "#{number_with_delimiter trouble.count} #{trouble.failed.positive? ? "failed" : "retrying"}"
  end

  # A source keeps only so many of them.
  def refused_count(refusal)
    refusal.count < RefusedRequest::KEPT ? pluralize(refusal.count, "request") : "#{RefusedRequest::KEPT}+ requests"
  end

  # An answer is worth repeating when it is a few words, such as no_service, and not a page or a JSON document.
  def answer_in_words(attempt)
    # The rest of an error is for its event and its connection.
    return attempt.error.split(/\.(?:\s|\z)/).first unless attempt.response_code

    body = attempt.response_body.to_s.squish.delete_prefix("#{attempt.response_code} ")
    [ attempt.response_code, (body if body.size <= 60 && !body.start_with?("<", "{", "[")) ].compact_blank.join(" ")
  end

  # What a line adds to the state of a delivery. The page of the event says it at length, see delivery_in_words.
  def delivery_reason(delivery)
    case delivery.state
    when :queued, :retrying
      wait_reason(delivery)
    when :failed
      [ delivery.last_error&.delete_suffix("."), (answer_in_words(delivery.last_attempt) if delivery.last_attempt) ].compact.join(" · ").presence
    when :delivered
      "in one message with others" if delivery.bundle_at
    end
  end

  def wait_reason(delivery)
    destination = delivery.destination

    if destination.down?
      safe_join [ "down since ", clock(destination.failing_since) ]
    elsif destination.throttled?
      safe_join [ "asked postie to wait until ", clock(destination.next_turn_at) ]
    elsif destination.next_turn_at && !delivery.next_attempt_at.future?
      "waits its turn, #{pace(destination)}"
    elsif delivery.bundle_at&.future?
      safe_join [ "goes out at ", clock(delivery.next_attempt_at), (" with its burst" if delivery.connection.bundles?) ]
    elsif delivery.last_attempt
      next_try(delivery)
    end
  end

  def next_try(delivery)
    delivery.next_attempt_at.future? ? "again in #{span(delivery.next_attempt_at - Time.current)}" : "trying now"
  end

  def counted(sources)
    capped = sources.any? { it.events_count > Wire::COUNTED }

    "#{number_with_delimiter sources.sum { [ it.events_count, Wire::COUNTED ].min }}#{"+" if capped}"
  end

  def bar_time(index)
    from = (Wire::Strip::BARS - index) * 5

    from == 5 ? "The last 5 min" : "#{from} to #{from - 5} min ago"
  end

  def bar_words(bar)
    [
      pluralize(bar.total, "event"),
      ("#{bar.troubled} failed or retrying" if bar.troubled.positive?),
      ("#{bar.unsent} not sent" if bar.unsent.positive?)
    ].compact.join(", ")
  end

  def empty_wire(wire)
    if wire.find
      { title: "No event here has “#{wire.find}”#{" in this time" if wire.range}.", body: ("postie looked through the newest #{number_with_delimiter Wire::SEARCHED} events." if wire.last_searched),
        action: ui_button("Clear the search", href: root_path(wire.with(find: nil)), data: { turbo_action: "replace" }) }
    elsif wire.range
      { title: "No event in this time.", action: ui_button("Any time", href: root_path(wire.with(range: nil)), data: { turbo_action: "replace" }) }
    elsif wire.attention?
      { title: "Nothing needs you.", body: "Every delivery here was delivered or skipped.", icon: :check_circle,
        action: ui_button("Show every event", href: root_path(wire.with(attention: nil)), data: { turbo_action: "replace" }) }
    elsif wire.before
      { title: "There is no older event." }
    else
      { title: "No event from this source yet.", action: ui_button("See its URL", href: source_path(wire.source)) }
    end
  end
end
