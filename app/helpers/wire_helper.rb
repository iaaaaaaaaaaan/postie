module WireHelper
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
      turbo:before-render@document->live#follow
      turbo:before-morph-element@document->live#keepNotice
      turbo:before-morph-element@document->live#spareElement
      turbo:before-morph-attribute@document->live#spareAttribute
      click@document->live#touch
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

  def stuck_title(delivery)
    if delivery.state == :skipped then "Nothing went to #{delivery.destination.name}"
    elsif delivery.last_attempt then "#{delivery.destination.name} did not take the message"
    else "postie could not send the message"
    end
  end

  # What became of a delivery, in whole sentences.
  def answer_in_full(delivery)
    attempt = delivery.last_attempt

    [
      delivery.last_error,
      attempt&.error,
      (delivery.destination.explain(attempt.response_code, attempt.response_body) if attempt&.response_code && attempt.error.nil?)
    ].compact_blank.join(" ")
  end

  # Its first sentence, which says what came back, and what that means.
  def answer_in_parts(delivery)
    answer, _, meaning = answer_in_full(delivery).partition(/\.(?:\s|\z)/)

    [ tag.strong(answer), meaning ]
  end

  # The cause that a person chose has a row, and so has what they are at, as the page says: it tells them there what became of
  # it, and no other row comes under their pointer.
  def wire_needs(wire, healths)
    id, name, at = Rack::Utils.parse_query(request.headers["X-Wire-Row"]).values_at("id", "name", "at")

    needs(healths:, recoveries: Wire::Recovery.all(problems, healths), resumed: Wire::Resumed.all(healths), refusals: Wire::Refusal.all, guided: (first_run.delivery if first_run.step.in?(%i[ message done ]))).tap do |needs|
      needs.keep { need_id(it) == dom_id(wire.cause) } if wire.cause
      needs.put(what_is_over(id, name, healths), at: at.to_i) if id.present? && needs.keep { need_id(it) == id }.empty?
    end
  end

  # One row for all that becomes of a thing.
  def need_id(need)
    case need
    in Wire::Problem | Wire::Recovery then dom_id(need.cause)
    in Watch then dom_id(need)
    in Wire::Health | Wire::Resumed then dom_id(need.connection, :wire)
    in Wire::ChangedShape then dom_id(need.source, :changed_shape)
    in Wire::Refusal then dom_id(need.newest.source, :refusal)
    in Wire::Over then need.id
    end
  end

  # What a need is about.
  def need_name(need)
    case need
    in Wire::Problem | Wire::Recovery then need.cause.place.name
    in Watch | Wire::Over then need.name
    in Wire::Health | Wire::Resumed then need.connection.name
    in Wire::ChangedShape then need.source.name
    in Wire::Refusal then need.newest.source.name
    end
  end

  # A row stays under the pointer while the page reads itself again, and as high as it was after a press in it.
  STEADY_ROW = { live_target: "row", controller: "steady", action: "turbo:submit-start->steady#press turbo:before-morph-attribute->steady#keep" }.freeze

  # The page says its name when it asks what became of it, for what it is about can be gone by then.
  def need_row(need, title:, **options, &)
    data = { **STEADY_ROW, name: need_name(need) }

    render "ui/list_item", id: need_id(need), title: tag.h3(title), status: need_status(need), data:, **options, &
  end

  # Each kind of row draws itself with its own partial.
  def render_need(need, **options)
    kind = need.class.name.demodulize.underscore

    render "wire/needs/#{kind}", kind.to_sym => need, **options
  end

  def need_status(need)
    case need
    in Wire::Problem then problem_status(need)
    in Wire::Recovery then ui_status(:healthy)
    in Wire::Over then (ui_status(need.status) if need.status)
    in Watch then ui_status(:unreadable)
    in Wire::Health then hold_status(need.connection, need.backlog)&.then { ui_status(it[:status], it[:label]) } || ui_status(need.state)
    in Wire::Resumed then need_status(need.health)
    in Wire::ChangedShape then need.gone.any? ? ui_status(:field_gone, gone_count(need.gone)) : ui_status(:healthy)
    in Wire::Refusal then ui_status(:refused, "#{refused_count need} refused")
    end
  end

  # Where a row is that has no room on the wire: a cause gets one there, and all others have a page.
  def need_link(need)
    name, path = case need
    in Wire::Problem then [ problem_title(need), root_path(cause_id: need.cause, anchor: dom_id(need.cause)) ]
    in Watch then [ need.name, source_path(need.source) ]
    in Wire::Health then [ need.connection.name, edit_connection_path(need.connection) ]
    in Wire::ChangedShape then [ need.source.name, edit_connection_path(need.lost.first.connection) ]
    in Wire::Refusal then [ need.newest.source.name, source_path(need.newest.source) ]
    end

    link_to name, path, class: "link"
  end

  # What the last try of a delivery got, and when.
  def last_try_in_words(delivery)
    if (attempt = delivery.last_attempt).nil? then delivery.last_error
    elsif attempt.response_code then "Last answer #{answer_in_words attempt} in #{milliseconds attempt.duration}, #{ago attempt.sent_at}."
    else "#{attempt.error} Tried #{ago attempt.sent_at}."
    end
  end

  # What a connection that does well waits for, after its state, in the few words that fit under its name.
  def brief_hold(health)
    destination, backlog = health.connection.destination, health.backlog

    case health.hold
    when :throttled then "sends again in #{span destination.next_turn_at - Time.current}"
    when :catching_up then pace(destination)
    when :in_line then backlog.burst_at ? safe_join([ ("in one message " if health.connection.bundles?), "at ", clock(backlog.burst_at) ]) : pace(destination)
    end
  end

  # What does well, with room for a few of them. One that holds something comes before the others when not all fit, and all
  # stay in one order, so that none changes its place when it starts or ends to hold.
  HEALTHY = 6

  def healthy_in_view(healths)
    healths.first(HEALTHY).sort_by { [ it.connection.name.downcase, it.connection.id ] }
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
  def wire_line(line, chosen, **options)
    kind = line.model_name.element

    render "wire/lines/#{kind}", kind.to_sym => line, chosen:, **options
  end

  def line_status(event)
    case event.state
    when nil then event.undelivered_state
    when :queued then event.current_deliveries.select { it.state == :queued }.all? { on_its_way?(it) } ? :on_its_way : :queued
    else event.state
    end
  end

  def delivery_status(delivery)
    delivery.state == :queued && on_its_way?(delivery) ? :on_its_way : delivery.state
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

  def ago(time)
    seconds = (Time.current - time).round

    seconds < 5 ? "now" : "#{span(seconds)} ago"
  end

  # The same in a sentence, with the full time on hover.
  def time_ago(time)
    shown_time(time) { ago(time).sub(/\Anow\z/, "just now") }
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

  # A source keeps only so many of them.
  def refused_count(refusal)
    refusal.count < RefusedRequest::KEPT ? refusal.count : "#{RefusedRequest::KEPT}+"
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
    return ("trying now" if delivery.state == :retrying) if on_its_way?(delivery)

    destination = delivery.target

    case delivery.wait
    when :down then safe_join [ "down since ", clock(destination.failing_since) ]
    when :throttled then safe_join [ "asked postie to wait until ", clock(destination.next_turn_at) ]
    when :turn then "waits its turn, #{pace(destination)}"
    when :burst then safe_join [ "goes out at ", clock(delivery.next_attempt_at), (" with its burst" if delivery.connection.bundles?) ]
    else next_try(delivery) if delivery.last_attempt
    end
  end

  # Nothing holds it, and it has the turn if there is a line.
  def on_its_way?(delivery)
    return false unless delivery.pending? && delivery.wait.in?([ nil, :turn ])

    !delivery.target.line? || (delivery.target.turn_now? && first_in_line?(delivery))
  end

  def next_try(delivery)
    delivery.next_attempt_at.future? ? "again in #{span(delivery.next_attempt_at - Time.current)}" : "trying now"
  end

  def counted(sources)
    capped = sources.any? { it.events_count > Wire::COUNTED }

    "#{number_with_delimiter sources.sum { [ it.events_count, Wire::COUNTED ].min }}#{"+" if capped}"
  end

  def bar_time(index)
    from = (Wire::Health::BARS - index) * 5

    from == 5 ? "The last 5 min" : "#{from} to #{from - 5} min ago"
  end

  def bar_words(bar)
    [ pluralize(bar.total, "event"), ("#{bar.unsent} not sent" if bar.unsent.positive?) ].compact.join(", ")
  end

  # Where the events of a cause failed. Those of a connection that moved failed at other places than the one that it has now, unless
  # it moved back.
  def failed_where(cause)
    return "Failed at #{cause.place.name}" unless cause.moved?

    "Failed #{cause.deliveries.failed.distinct.pluck(:destination_id) == [ cause.target.id ] ? "at" : "before"} #{cause.target.name}"
  end

  def empty_wire(wire, bare: false)
    if wire.find
      { title: "No event here has “#{wire.find}”#{" in this time" if wire.range}.", body: ("postie looked through the newest #{number_with_delimiter Wire::SEARCHED} events." if wire.last_searched),
        action: ui_button("Clear the search", href: root_path(wire.with(find: nil)), data: { turbo_action: "replace" }) }
    elsif wire.range
      { title: "No event in this time.", action: ui_button("Any time", href: root_path(wire.with(range: nil)), data: { turbo_action: "replace" }) }
    elsif wire.attention?
      { title: "Nothing needs you.", body: "Every delivery here was delivered or skipped.",
        action: ui_button("Show every event", href: root_path(wire.with(attention: nil)), data: { turbo_action: "replace" }) }
    elsif wire.before
      { title: "There is no older event.", body: "postie keeps an event for #{Event::KEPT_FOR.inspect}." }
    elsif wire.cause # such as an outage, whose deliveries wait and do not fail
      { title: "No event #{failed_where(wire.cause).downcase_first}.", action: ui_button("Show every event", href: root_path(wire.with(cause_id: nil)), data: { turbo_action: "replace" }) }
    elsif wire.source
      { title: "No event from this source #{so_far wire.source}.", action: ui_button(wire.source.watch ? "See its checks" : "See its URL", href: source_path(wire.source)) }
    else
      { title: "No event in the last #{Event::KEPT_FOR.inspect}", body: "The next one shows up here by itself. The page of a source has its URL and can send a sample.",
        action: ui_button("See the sources", href: sources_path, variant: bare ? :primary : :secondary) }
    end
  end

  private
    # The next turn takes the oldest that is due. Read once for the page, since a line can be long.
    def first_in_line?(delivery)
      @first_in_line ||= Delivery.waiting.due.joins(:connection).group("connections.destination_id").minimum(:id)
      @first_in_line[delivery.target.id] == delivery.id
    end

    # What there is to say where a person is, once nothing there needs somebody.
    def what_is_over(id, name, healths)
      kind, number = id.scan(/\A(\w+)_(\d+)\z/).first
      over = Wire::Over.new(id:, name:, words: "Nothing here needs you any more.")

      case kind
      when "cause"
        cause = Cause.find_by(id: number) or return over
        cause.deliveries.dismissed.where.not(dismissed_by_id: nil).exists? ? over.with(words: "Marked as not needed.") : elsewhere(over, cause.target, healths)
      when "wire_connection"
        health = healths.find { it.connection.id == number.to_i } or return over
        health.needy? ? elsewhere(over, health.connection.destination, healths) : health
      when "changed_shape_source"
        closed = LostField.where(connection: Connection.where(source_id: number)).exists?(closed_at: Wire::Recovery::NEWS_FOR.ago..)
        closed ? over.with(words: "Closed. postie tells you when another field is gone.", status: :healthy) : over
      else over
      end
    end

    # When something at this destination needs somebody in another row: what failed there, or else what is tried again.
    def elsewhere(over, destination, healths)
      needs = problems.select { it.target == destination }.presence || healths.select { it.needy? && !it.connection.paused? && it.connection.destination == destination }

      needs.any? ? over.with(words: safe_join([ "Another row says more: ", safe_join(needs.map { need_link(it) }, ", "), "." ])) : over
    end
end
