module EventsHelper
  READINGS = {
    "form" => "It came as form fields. postie read each one into the payload, " \
      "and a name that came more than once into a list.",
    "payload" => "It came as a form with JSON in its payload field. postie read that JSON.",
    "text" => "It came as plain text. postie read it as one string."
  }.freeze

  def event_title(event)
    if event.summary.title == "event"
      "Event"
    else
      event.summary.title
    end
  end

  def event_facts(event)
    [
      link_to(event.source.name, source_path(event.source)),
      dated(event.came_at),
      number_to_human_size(event.size),
      "Event #{event.id}",
      ("A sample" if event.sample?)
    ].compact
  end

  def back_to_wire_path
    wire, filters = request.referer.to_s.split("?", 2)

    if wire == wire_url && filters
      "#{wire_path}?#{filters}#events"
    else
      wire_path
    end
  end

  def so_far(receiver)
    if receiver.created_at.before?(Event::KEPT_FOR.ago)
      "in the last #{Event::KEPT_FOR.inspect}"
    else
      "yet"
    end
  end

  def original_of(event)
    name = "event #{event.repeat_of_id}"

    if Event.exists?(event.repeat_of_id)
      link_to name, event_path(event.repeat_of_id)
    else
      "#{name}, which is gone"
    end
  end

  def how_payload_came(event)
    READINGS[event.read_as]
  end

  def start_of_payload(event)
    unless event.shown_whole?
      "Here are the first #{number_to_human_size Event::Wired::SHOWN} of its " \
        "#{number_to_human_size event.body_size}. The download has all of it."
    end
  end

  def pretty_payload(event)
    if event.shown_whole?
      JSON.pretty_generate parse_with_numbers_as_sent(event.shown_body)
    else
      Event::JsonStart.new(event.shown_start).pretty
    end
  end

  def signature_that_matched(event)
    check = Source::Kind.find(event.signature_check).signature_title

    if event.old_secret_id
      "The signature matched (#{check}), made with a secret that was replaced."
    else
      "The signature matched (#{check})."
    end
  end

  def why_unsent(event, state, places)
    name = event.source.name
    return "#{name} is deleted, and its events go with it." unless event.source.staying?

    case state
    when :repeat
      safe_join [
        "#{name} sent the same id, #{event.sender_id}, again within 7 days. This repeats ", original_of(event), "."
      ]
    when :before_connection
      "A connection sends what comes after it was made."
    when :connection_deleted
      why_it_may_have_arrived(event, places)
    else
      "Nothing takes the events of #{name} yet. Once something does, you can send this event from here."
    end
  end

  def unsent_control(event, state, places)
    return unless event.source.staying?

    if state == :repeat
      ui_button "Send anyway", href: event_release_path(event), method: :post, icon: :destinations
    elsif state == :before_connection
      ui_button "Send it now", href: event_release_path(event), method: :post, icon: :destinations
    elsif state == :connection_deleted && places.any?
      render "events/release_dialog", event:, places:
    else
      ui_button "Send it somewhere", href: new_connection_path(source_id: event.source)
    end
  end

  private
    def why_it_may_have_arrived(event, places)
      went = safe_join [
        "This event went to a connection at ", clock(event.sent_at),
        ". The connection was deleted later, and its deliveries with it."
      ]
      what_next = "Once there is another, you can send this event from here." if places.none?

      safe_join [ went, what_next ].compact, " "
    end

    def parse_with_numbers_as_sent(json)
      JSON.parse(json, allow_duplicate_key: true, decimal_class: JSON::Fragment)
    end
end
