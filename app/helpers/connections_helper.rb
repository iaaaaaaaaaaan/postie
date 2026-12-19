module ConnectionsHelper
  HOLDS = {
    paused: { label: "Paused", tone: :info, icon: :pause },
    throttled: { label: "Waiting", tone: :info, icon: :clock },
    down: { label: "Retrying", tone: :warning, icon: :refresh },
    catching_up: { label: "Catching up", tone: :info, icon: :refresh },
    in_line: { label: "Waiting", tone: :info, icon: :clock }
  }.freeze

  # Why the deliveries of a connection wait, with how many wait, or nil when they go out as they come.
  def connection_status(connection, held)
    hold = connection.hold || (:in_line if held > 1 || (held == 1 && connection.destination.failing_since) || connection.in_line?(held))
    return unless hold

    HOLDS.fetch(hold) => { label:, tone:, icon: }
    { label: [ label, held_count(held) ].compact.join(" · "), tone:, icon:, words: hold_in_words(hold, connection, held) }
  end

  def held_count(held)
    "#{number_with_delimiter held} held" if held.positive?
  end

  # What happens to events as long as none of them waits.
  def flow_in_words(connection)
    return "Events go out as they come." unless connection.bundles?

    "The first #{connection.bundle_over} events in #{Connection::BUNDLE_WITHIN.fetch(connection.bundle_within)} go out one by one, and those after them as one message."
  end

  def resume_label(connection, held)
    held.positive? && !connection.destination.down? && !connection.destination.throttled? ? "Resume and send #{number_with_delimiter held}" : "Resume"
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
      ahead = delivery.ahead

      ahead.zero? ? "It goes out next." : "#{pluralize(number_with_delimiter(ahead), "older delivery")} #{ahead == 1 ? "goes" : "go"} out before this one, #{pace(delivery.destination)}."
    end

    def next_try_in_words(delivery)
      time = delivery.bundle_at&.future? ? [ "It goes out at ", clock(delivery.next_attempt_at) ] : [ "Next try: ", next_try(delivery) ]

      safe_join [ *time, (", in one message with the rest of its burst" if delivery.bundle_at && delivery.connection.bundles?), "." ]
    end

    def hold_in_words(hold, connection, held)
      destination, count = connection.destination, number_with_delimiter(held)
      last_answer = "Last answer #{destination.last_answer.delete_suffix(".")}." if destination.last_answer

      case hold
      when :paused
        case held
        when 0 then "New events wait here until you resume."
        when 1 then "1 delivery waits here, and new events join it."
        else "#{count} deliveries wait here, and new events join them."
        end
      when :throttled
        "#{destination.name} asked postie to wait. #{count} waiting, sending again in #{distance_of_time_in_words Time.current, destination.next_turn_at, include_seconds: true}."
      when :down
        next_try = held.positive? ? "Holding #{count}. Trying the oldest every #{Destination::TRY_EVERY.inspect}." : "The next event tries it."
        safe_join [ destination.name, " down since ", clock(destination.failing_since), ". ", [ next_try, last_answer ].compact.join(" ") ]
      when :catching_up
        "#{destination.name} answers again.#{" Sending the #{count} held, oldest first, #{pace(destination)}." if held.positive?}"
      when :in_line
        if (time = connection.bundle_due_at)
          safe_join [ "#{count} waiting, to go #{"as one message " if connection.bundles?}at ", clock(time), "." ]
        elsif destination.next_turn_at
          "#{count} waiting, sending #{pace(destination)}."
        else
          [ "#{count} waiting for another try.", last_answer ].compact.join(" ")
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
