module ConnectionsHelper
  HOLDS = {
    approval: { label: "Waits for approval", tone: :warning, icon: :clock },
    full: { label: "Waiting", tone: :info, icon: :clock },
    paused: { label: "Paused", tone: :info, icon: :pause },
    throttled: { label: "Waiting", tone: :info, icon: :clock },
    down: { label: "Retrying", tone: :warning, icon: :refresh },
    catching_up: { label: "Catching up", tone: :info, icon: :refresh },
    in_line: { label: "Waiting", tone: :info, icon: :clock }
  }.freeze

  # Why the deliveries of a connection wait, with how many wait, or nil when they go out as they come.
  def connection_status(connection, held)
    hold = connection.hold || (:in_line if held > 1 || (held == 1 && connection.destination.failing_since))
    return unless hold

    HOLDS.fetch(hold) => { label:, tone:, icon: }
    { label: [ label, ("#{number_with_delimiter held} held" if held.positive?) ].compact.join(" · "), tone:, icon:, words: hold_in_words(hold, connection, held) }
  end

  private
    def hold_in_words(hold, connection, held)
      destination, count = connection.destination, number_with_delimiter(held)
      last_answer = "Last answer #{destination.last_answer.delete_suffix(".")}." if destination.last_answer

      case hold
      when :approval
        "#{destination.name} asked for these events. Nothing goes to it before you approve.#{" #{pluralize held, "event"} #{held == 1 ? "waits" : "wait"} for that." if held.positive?}"
      when :full
        safe_join [
          "#{destination.name} takes #{connection.subscription.per_hour} an hour from #{connection.source.name}. ",
          (held.positive? ? "Holding #{count}. The next goes at " : "A new event waits until "), clock(connection.subscription.full_until), "."
        ]
      when :paused
        case held
        when 0 then "New events wait here until you resume."
        when 1 then "1 delivery waits here, and new events join it."
        else "#{count} deliveries wait here, and new events join them."
        end
      when :throttled
        "#{destination.who.upcase_first} asked postie to wait. #{count} waiting, sending again in #{distance_of_time_in_words Time.current, destination.next_turn_at, include_seconds: true}."
      when :down
        next_try = held.positive? ? "Holding #{count}. Trying the oldest every #{Destination::TRY_EVERY.inspect}." : "The next event tries it."
        safe_join [ destination.name, " down since ", clock(destination.failing_since), ". ", [ next_try, last_answer ].compact.join(" ") ]
      when :catching_up
        "#{destination.name} answers again.#{" Sending the #{count} held, oldest first, #{pace(destination)}." if held.positive?}"
      when :in_line
        if (time = connection.deliveries.pending.where(bundle_at: Time.current..).minimum(:bundle_at))
          safe_join [ "#{count} waiting, to go as one message at ", clock(time), "." ]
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
