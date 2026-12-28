module ResendsHelper
  def choice_title(choice)
    if choice.events.one?
      "Send event #{choice.events.sole} again"
    else
      "Send #{number_with_delimiter(choice.events.size)} events again"
    end
  end

  def part_title(part)
    safe_join [ "#{how_it_ended(part)}: ", part.connection.source.name, " to ", part.from.name ]
  end

  def part_in_words(part)
    if part.kind == :skipped
      skipped_again_in_words(part)
    elsif part.kind == :arrived && !part.moved?
      second_time_in_words(part)
    else
      goes_in_words(part)
    end
  end

  def part_warnings(part)
    failing = failing_with(part).map { |problem| failing_warning(part, problem) }
    [ lost_answer_warning(part), paused_warning(part), down_warning(part), *failing ].compact
  end

  def left_out_in_words(choice)
    [ waiting_already(choice.waiting), at_no_connection(choice.nowhere) ].compact
  end

  private
    def how_it_ended(part)
      count = number_with_delimiter(part.ids.size)

      case part.kind
      when :lost
        "#{count} failed"
      when :unneeded
        part.one? ? "1 is not needed any more" : "#{count} are not needed any more"
      when :arrived
        "#{count} arrived already"
      when :skipped
        part.one? ? "1 was skipped" : "#{count} were skipped"
      else
        raise ArgumentError, "no words for #{part.kind}"
      end
    end

    def skipped_again_in_words(part)
      again =
        if part.one?
          "The connection looks at it again, and can skip it again."
        else
          "The connection looks at them again, and can skip them again."
        end
      elsewhere = "What it sends goes to #{part.to.name} now." if part.moved?

      [ again, elsewhere ].compact.join(" ")
    end

    def second_time_in_words(part)
      name = part.to.name
      new_id = " with a new ID" if part.to.class.ids?

      if part.one?
        "It goes a second time#{new_id}, so #{name} gets it twice."
      else
        "They go a second time#{new_id}, so #{name} gets each of them twice."
      end
    end

    def goes_in_words(part)
      goes = part.one? ? "It goes" : "They go"
      elsewhere = "to #{part.to.name} now," if part.moved?

      "#{[ goes, elsewhere, as_what(part) ].compact.join(" ")}."
    end

    def as_what(part)
      if !part.to.class.ids?
        part.one? ? "as a new message" : "as new messages"
      elsif part.kind == :arrived
        part.one? ? "with a new ID" : "with new IDs"
      else
        "with the same ID as before"
      end
    end

    def lost_answer_warning(part)
      if part.kind.in?(%i[ lost unneeded ])
        lost_answers_in_words(Delivery.where(id: part.ids), part.to, one: part.one?)
      end
    end

    def paused_warning(part)
      return unless part.connection.paused?

      name, kept = part.connection.name, Event::KEPT_FOR.inspect

      if part.one?
        "#{name} is paused, so it waits until someone resumes it, or until the event is #{kept} old."
      else
        "#{name} is paused, so they wait until someone resumes it, or until the events are #{kept} old."
      end
    end

    def down_warning(part)
      if part.to.down?
        wait = part.one? ? "it waits" : "they wait"
        safe_join [
          part.to.name, " has been down since ", clock(part.to.failing_since), ", so #{wait} until it answers."
        ]
      end
    end

    def failing_with(part)
      problems.select { |problem| problem.state == :failing && part.stopped_by?(problem.cause) }
    end

    def failing_warning(part, problem)
      them = part.one? ? "it" : "them"
      title = link_to(problem_title(problem), wire_path(anchor: dom_id(problem.cause)))

      if problem.cause.large?
        safe_join [ title, ". Another try gets the same result." ]
      else
        safe_join [
          title, ". Send again here sends #{them} without a check. ",
          "The wire sends one first, and the others only once it arrived."
        ]
      end
    end

    def waiting_already(count)
      if count == 1
        "1 delivery is waiting already."
      elsif count.positive?
        "#{number_with_delimiter(count)} deliveries are waiting already."
      end
    end

    def at_no_connection(count)
      if count == 1
        "1 event is at no connection: it is a repeat, came before one was there, or lost the one that was there."
      elsif count.positive?
        "#{number_with_delimiter(count)} events are at no connection: they are repeats, came before one was there, " \
          "or lost the one that was there."
      end
    end
end
