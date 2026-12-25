module ResendsHelper
  def part_title(part)
    count = number_with_delimiter(part.ids.size)
    what = { lost: "did not arrive", skipped: part.ids.one? ? "was skipped" : "were skipped", arrived: "arrived already" }.fetch(part.kind)

    safe_join [ "#{count} #{what}: ", part.connection.source.name, " to ", part.from.name ]
  end

  def part_in_words(part)
    one, target = part.ids.one?, part.connection.destination
    goes = "#{one ? "It goes" : "They go"}#{" to #{target.name} now," if part.moved?}"

    if part.kind == :skipped then "The connection looks at #{one ? "it" : "them"} again, and can skip #{one ? "it" : "them"} again.#{" What it sends goes to #{target.name} now." if part.moved?}"
    elsif part.kind == :arrived && !part.moved? then "#{goes} a second time#{" with a new ID" if target.class.ids?}, so #{target.name} gets #{one ? "it" : "each of them"} twice."
    elsif target.class.ids? then "#{goes} with #{part.kind == :lost ? "the same ID as before" : one ? "a new ID" : "new IDs"}."
    else "#{goes} as #{one ? "a new message" : "new messages"}."
    end
  end

  # What a person would want to know before, as these can fail or wait again. What fails at a destination fails for every event
  # that goes there, and what fails at a connection only for the events that failed for it.
  def part_warnings(part)
    connection, destination, one = part.connection, part.connection.destination, part.ids.one?
    causes = Delivery.where(id: part.ids).distinct.pluck(:cause_id)
    failing = problems.select { it.state == :failing && (it.cause.destination == destination || (it.cause.connection && causes.include?(it.cause.id))) }

    [
      ("#{connection.name} is paused, so #{one ? "it waits" : "they wait"} until someone resumes it, or until the #{one ? "event is" : "events are"} #{Event::KEPT_FOR.inspect} old." if connection.paused?),
      (safe_join([ destination.name, " has been down since ", clock(destination.failing_since), ", so #{one ? "it waits" : "they wait"} until it answers." ]) if destination.down?),
      *failing.map { |problem|
        safe_join([ link_to(problem_title(problem), root_path(anchor: dom_id(problem.cause))), problem.cause.large? ? ". Another try gets the same result." :
          ". Send again here sends #{one ? "it" : "them"} without a check. The wire sends one first, and the others only once it arrived." ])
      }
    ].compact
  end

  def left_out_in_words(choice)
    [
      ("#{pluralize number_with_delimiter(choice.waiting), "delivery"} #{choice.waiting == 1 ? "is" : "are"} on the way already." if choice.waiting.positive?),
      ("#{pluralize number_with_delimiter(choice.copies), "delivery"} did not arrive, but the sender sent the event again, and that copy did or is on its way." if choice.copies.positive?),
      ("#{pluralize number_with_delimiter(choice.nowhere), "event"} #{choice.nowhere == 1 ? "is" : "are"} at no connection: #{choice.nowhere == 1 ? "it is a repeat" : "they are repeats"}, came before one was there, or lost the one that was there." if choice.nowhere.positive?)
    ].compact
  end
end
