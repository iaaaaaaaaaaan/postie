module ConnectionsHelper
  HOLDS = {
    paused: { label: "Paused", tone: :info, icon: :pause },
    retrying: { label: "Retrying", tone: :warning, icon: :refresh },
    throttled: { label: "Waiting", tone: :info, icon: :clock },
    down: { label: "Retrying", tone: :warning, icon: :refresh },
    catching_up: { label: "Catching up", tone: :info, icon: :refresh },
    in_line: { label: "Waiting", tone: :info, icon: :clock }
  }.freeze

  # Why the deliveries of a connection wait, with how many wait, or nil when they go out as they come. The wire has the
  # same word for it, see Wire::Strip#health.
  def connection_status(connection, backlog)
    hold = connection.hold || (:retrying if retries(connection).positive?) || (:in_line if connection.in_line?(backlog))
    return unless hold

    HOLDS.fetch(hold) => { label:, tone:, icon: }
    { label: [ label, held_count(backlog) ].compact.join(" · "), tone:, icon:, words: hold_in_words(hold, connection, backlog) }
  end

  def held_count(backlog)
    "#{number_with_delimiter backlog.count} held" if backlog.any?
  end

  # What happens to events as long as none of them waits.
  def flow_in_words(connection)
    return "Events go out as they come." unless connection.bundles?

    "The first #{connection.bundle_over} events in #{Connection::BUNDLE_WITHIN.fetch(connection.bundle_within)} go out one by one, and those after them as one message."
  end

  # What a person wants to know before they press Pause.
  def pause_hint
    tag.span "Pause holds new events here until you resume. None is lost.", id: "pause-hint"
  end

  def resume_label(connection, backlog)
    backlog.any? && !connection.destination.down? && !connection.destination.throttled? ? "Resume and send #{number_with_delimiter backlog.count}" : "Resume"
  end

  # Why a delivery waits, or that its message had more events than this one, or nil.
  def delivery_in_words(delivery)
    if delivery.pending?
      safe_join [ wait_in_words(delivery), " See ", link_to(delivery.connection.name, edit_connection_path(delivery.connection)), "." ]
    elsif (others = delivery.others_in_message).positive?
      "It went out in one message with #{pluralize(others, "other event")}."
    end
  end

  private
    # How many of its deliveries wait for another try.
    def retries(connection)
      troubles.find { it.connection == connection }&.retrying.to_i
    end

    def wait_in_words(delivery)
      destination = delivery.destination

      case delivery.hold
      when :paused then "Its connection is paused, so it waits until someone resumes it."
      when :throttled then safe_join [ destination.name, " asked postie to wait until ", clock(destination.next_turn_at), "." ]
      when :down then safe_join [ destination.name, " has been down since ", clock(destination.failing_since), ". postie tries the oldest delivery every #{Destination::TRY_EVERY.inspect}, and sends the others once one gets through." ]
      else safe_join [ ("#{destination.name} answers again. " if destination.catching_up?), delivery.next_attempt_at.future? ? next_try_in_words(delivery) : turn_in_words(delivery) ]
      end
    end

    def turn_in_words(delivery)
      return "It is on its way." unless delivery.destination.line?

      ahead = delivery.ahead

      ahead.zero? ? "It goes out next." : "#{pluralize(number_with_delimiter(ahead), "older delivery")} #{ahead == 1 ? "goes" : "go"} out before this one, #{pace(delivery.destination)}."
    end

    def next_try_in_words(delivery)
      time = delivery.bundle_at&.future? ? [ "It goes out at ", clock(delivery.next_attempt_at) ] : [ "Next try: ", next_try(delivery) ]

      safe_join [ *time, (", in one message with the rest of its burst" if delivery.bundle_at && delivery.connection.bundles?), "." ]
    end

    def hold_in_words(hold, connection, backlog)
      destination, count = connection.destination, number_with_delimiter(backlog.count)
      last_answer = "Last answer #{destination.last_answer.delete_suffix(".")}." if destination.last_answer

      case hold
      when :paused
        case backlog.count
        when 0 then "New events wait here until you resume."
        when 1 then "1 delivery waits here, and new events join it."
        else "#{count} deliveries wait here, and new events join them."
        end
      when :throttled
        "#{destination.name} asked postie to wait. #{count} waiting, sending again in #{distance_of_time_in_words Time.current, destination.next_turn_at, include_seconds: true}."
      when :down
        next_try = backlog.any? ? "Holding #{count}. Trying the oldest every #{Destination::TRY_EVERY.inspect}." : "The next event tries it."
        safe_join [ destination.name, " down since ", clock(destination.failing_since), ". ", [ next_try, last_answer ].compact.join(" ") ]
      when :catching_up
        "#{destination.name} answers again.#{" Sending the #{count} held, oldest first, #{pace(destination)}." if backlog.any?}"
      when :retrying, :in_line
        if backlog.burst_at
          safe_join [ "#{count} waiting, to go #{"as one message " if connection.bundles?}at ", clock(backlog.burst_at), "." ]
        elsif connection.in_line?(backlog)
          "#{count} waiting, sending #{pace(destination)}."
        else
          [ "#{number_with_delimiter retries(connection)} waiting for another try.", last_answer ].compact.join(" ")
        end
      end
    end

    def clock(time)
      time_tag time, "#{time.to_fs(time.today? ? :time : :short)} UTC"
    end

    def pace(destination)
      rate = destination.rate || Destination::CATCH_UP_RATE

      rate < 1 ? "up to #{(rate * 60).round} a minute" : "up to #{rate} a second"
    end
end
