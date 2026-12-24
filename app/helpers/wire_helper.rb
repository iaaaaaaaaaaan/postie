module WireHelper
  HEALTHS = {
    failing: { label: "Failing", tone: :danger, icon: :x_circle },
    healthy: { label: "Healthy", tone: :success, icon: :check_circle },
    quiet: { label: "Quiet", tone: :neutral, icon: :clock },
    **ConnectionsHelper::HOLDS
  }.freeze

  RANGES = { "hour" => "Last hour", "6_hours" => "Last 6 hours", "day" => "Last day", "week" => "Last 7 days" }.freeze

  # A page that reads itself again on each signal of the stream. Turbo shows no preview of it after a link: that old copy
  # would listen and read itself again too, and cancel the visit of the person.
  def live_page(stream, **options, &)
    turbo_exempts_page_from_preview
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
      turbo:before-render@document->live#follow
      turbo:before-morph-element@document->live#keepNotice
      turbo:before-morph-element->live#spareElement
      turbo:before-morph-attribute->live#spareAttribute
      click->live#touch
      pointermove->live#move
      focusin->live#point
    ACTIONS
  end

  def first_run
    @first_run ||= FirstRun.new
  end

  # A name that only one machine or one network knows: one without a dot, one under a name that no registry gives out,
  # and one under a name that private networks use, as RFC 6762 lists them. Also the addresses that a private network
  # shares with others, and the ones that name no machine.
  LOCAL_NAME = /\A[^.:]+\z|\.(localhost|local|internal|home\.arpa|test|example|invalid|lan|home|corp|intranet|private)\z/
  SHARED_ADDRESSES = IPAddr.new("100.64.0.0/10")
  NO_ADDRESS = [ IPAddr.new("0.0.0.0/8"), IPAddr.new("::/128") ]

  # Whether no service on the internet can send to a host. A name can end with the dot of the root.
  def out_of_reach?(host)
    host = host.delete_suffix(".")

    host.match?(LOCAL_NAME) || IPAddr.new(host).then do |address|
      address.loopback? || address.private? || address.link_local? || SHARED_ADDRESSES.include?(address) || NO_ADDRESS.any? { it.include?(address) }
    end
  rescue IPAddr::InvalidAddressError
    false
  end

  # What still gets to a source that no service on the internet can reach.
  def out_of_reach_note(source)
    ways = case source.admits
    when :anything then "A sample or a paste works from here, and so does a terminal."
    when :signed then "A sample or a paste works from here, because postie signs them with the secret of the check."
    end

    [ "A service on the internet cannot send to it.", ways ].compact.join(" ")
  end

  # What postie waits for in the second step of a first run. Its room is kept in each step after it, so that a name that
  # breaks this line moves no title. A name that came with the first event was not in it.
  def first_wait(source)
    return safe_join([ "Watching for the first new item of ", tag.strong(source.name) ]) if source.watch

    named = source.given_name || (source.sender && !named_by_first_event?(source))
    safe_join([ "Listening for the first webhook", *([ " from ", tag.strong(source.name) ] if named) ])
  end

  # The log has that change just before the event, by postie for a webhook, and by the person for what one pasted.
  def named_by_first_event?(source)
    first = source.events.order(:id).pick(:created_at)
    first.present? && Change.updated.at(source.change_place).exists?(created_at: 1.second.before(first)..first)
  end

  def stuck_title(destination, delivery)
    if delivery.state == :skipped then "Nothing went to #{destination.name}"
    elsif delivery.last_attempt then "#{destination.name} did not take the message"
    else "postie could not send the message"
    end
  end

  # What became of a delivery, in whole sentences.
  def answer_in_full(delivery)
    attempt = delivery.last_attempt

    [
      delivery.last_error,
      attempt&.error,
      (delivery.connection.destination.explain(attempt.response_code, attempt.response_body) if attempt&.response_code && attempt.error.nil?)
    ].compact_blank.join(" ")
  end

  # Its first sentence, which says what came back, and what that means.
  def answer_in_parts(delivery)
    answer, _, meaning = answer_in_full(delivery).partition(/\.(?:\s|\z)/)

    [ tag.strong(answer), meaning ]
  end

  # The guide of a first run speaks for its message. A card for the same failure would say it again, but one for more of
  # them can send them all.
  def unguided_problems
    guided = first_run.delivery.cause_id if first_run.stuck?

    problems.reject { it.cause.id == guided && it.failed == 1 }
  end

  # One that a person chooses from holds still, or a line could move from under the pointer.
  def wire_page(wire, &)
    wire.choosing? ? tag.div(class: "wire", &) : live_page(:wire, class: "wire", &)
  end

  def wire_rate
    minute = Event.where(created_at: 1.minute.ago..).count

    if minute.positive? then "#{pluralize(number_with_delimiter(minute), "event")} in the last minute"
    elsif last = Event.maximum(:created_at) then "Last event #{ago(last)}"
    end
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

    "Sent again#{" by #{last.resent_by.name}" if last.resent_by}, #{ago last.resent_at}"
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

    # A mark right after the code parts it from the answer, as in "400:bad" and 451-4.7.1 of a mail server. One after a space
    # belongs to the answer when no space follows it, as in "400 -1 is no price".
    body = attempt.response_body.to_s.squish.sub(/\A#{attempt.response_code}([:,-]\s*|\s+([:,-](\s+|\z))?|\z)/, "")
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

    case delivery.wait
    when :down then safe_join [ "down since ", clock(destination.failing_since) ]
    when :throttled then safe_join [ "asked postie to wait until ", clock(destination.next_turn_at) ]
    when :turn then "waits its turn, #{pace(destination)}"
    when :burst then safe_join [ "goes out at ", clock(delivery.next_attempt_at), (" with its burst" if delivery.connection.bundles?) ]
    else next_try(delivery) if delivery.last_attempt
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
      { title: "There is no older event.", body: "postie keeps an event for #{Event::KEPT_FOR.inspect}." }
    elsif wire.cause # such as an outage, whose deliveries wait and do not fail
      { title: "No event failed at #{wire.cause.target.name}.", action: ui_button("Show every event", href: root_path(wire.with(cause_id: nil)), data: { turbo_action: "replace" }) }
    elsif wire.source
      { title: "No event from this source #{so_far wire.source}.", action: ui_button(wire.source.watch ? "See its checks" : "See its URL", href: source_path(wire.source)) }
    else
      { title: "No event in the last #{Event::KEPT_FOR.inspect}.", body: "postie keeps none for longer. The next one shows up here by itself.", action: ui_button("See the sources", href: sources_path) }
    end
  end
end
