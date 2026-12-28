module CausesHelper
  OTHERS_FOLLOW = "Once one message gets through, the others follow by themselves."

  def problem_title(problem)
    cause, name = problem.cause, problem.target.name
    return "Sending #{number_with_delimiter problem.going} to #{name} again" if problem.state == :going

    case cause.reason
    when "credential" then "#{name} refuses postie's credential"
    when "setup" then "#{name} does not take what postie sends"
    when "outage" then problem.target.down? ? "#{name} is down" : "#{name} was down too long"
    when "message" then "#{cause.connection.name} cannot send some events"
    when "memory" then "#{cause.connection.name} ran out of memory"
    when "large" then "#{cause.connection.name} cannot send events this large"
    when "moved" then "#{cause.connection.name} has not sent what failed before it came here"
    end
  end

  def problem_status(problem)
    case problem.state
    when :failing then ui_status(:failed, "#{number_with_delimiter problem.failed} failed")
    when :down then ui_status(:down, status_label(:down, "#{number_with_delimiter problem.waiting} held"))
    when :going then ui_status(:queued, "#{number_with_delimiter problem.going} waiting")
    end
  end

  # For what the deliveries of a connection failed, each with the way to its row and its events on the wire.
  def failures_in_words(connection)
    @failed_for ||= Current.project.deliveries.failed.distinct.pluck(:connection_id, :cause_id).to_set

    problems.select { @failed_for.include?([ connection.id, it.cause.id ]) }.map do |problem|
      row = wire_path(cause_id: problem.cause, anchor: dom_id(problem.cause))
      link_to(problem_title(problem), row, data: { turbo_frame: "_top" }) + "."
    end
  end

  # What came back, what to do about it, and whether something can be there already.
  def problem_answer(problem)
    if problem.state == :down
      safe_join [ last_answer_of(problem.target, "Its last answer was"), OTHERS_FOLLOW ].compact, " "
    else
      [ what_came_back(problem.newest), problem_advice(problem), lost_answers_of(problem) ].compact_blank.join(" ")
    end
  end

  # That postie gave up, and what came back or what the transform said.
  def what_came_back(delivery)
    [ delivery.last_error, delivery.complaint ].compact.uniq.map { |error| sentence(error) }.join(" ")
  end

  # What a check finds or found, or why none can go out now, which a screen reader hears when it changes. Then since when, but
  # not beside what became of a check, which is news.
  def problem_note(problem)
    verdict = problem_verdict(problem)

    safe_join [ tag.span(verdict, role: "status"), *(problem_facts(problem, named: verdict) if verdict.nil? || problem.obstacle) ], " "
  end

  # Where a person repairs what made this delivery fail. The editor of a connection opens with its event. There is no such
  # delivery while all that failed is on its way again.
  def repair_path(cause, delivery)
    cause.destination ? edit_destination_path(cause.destination) : edit_connection_path(cause.connection, event_id: delivery&.event_id)
  end

  # Where a person resumes what is paused.
  def problem_resume(problem)
    if problem.connections.one?
      ui_button "See the connection", href: edit_connection_path(problem.connections.sole)
    else
      ui_button "See the connections", href: connections_path
    end
  end

  def send_rest_label(problem)
    if problem.state == :down then "Try it now"
    elsif problem.failed == 1 then "Send it again"
    else "Send all #{number_with_delimiter problem.failed} again"
    end
  end

  # The same button while a check runs. Its words are shorter.
  def sending_label(problem)
    words = if standstill then "Waiting…"
    elsif problem.state == :down then "Trying it…"
    elsif problem.failed == 1 then "Sending it…"
    else "Sending one…"
    end

    ui_meanwhile words, instead_of: send_rest_label(problem)
  end

  # Why none can go out does not take the place of a check whose message may have arrived.
  def problem_verdict(problem)
    return check_in_words(problem) if problem.checking? || problem.obstacle.nil?

    safe_join [ (check_in_words(problem) if problem.check&.may_have_arrived?), obstacle_in_words(problem.cause, problem.obstacle) ].compact, " "
  end

  # How the others go, after one of them did or because a person chose them.
  def going_in_words(problem)
    arrived = "One message arrived." if problem.check&.arrived?
    in_order = "These go out oldest first, #{pace problem.target}." if problem.going > 1

    [ arrived, in_order ].compact.join(" ").presence
  end

  def check_in_words(problem)
    check = problem.check or return
    by = "the check that #{check.user.name} started at "

    if check.running?
      running_check_in_words(problem)
    elsif check.error
      again = check.error == problem.newest&.complaint
      lost = lost_answer_in_words(problem.target, problem.target) if check.answer_lost?

      safe_join [
        safe_join([ tag.strong("The check failed"), (" in the same way" if again), " at ", clock(check.ended_at), "." ]),
        (sentence(check.error) unless again),
        lost,
        (nothing_else_in_words(check) if problem.failed > 1)
      ].compact, " "
    elsif (failed = problem.failed_since_check).positive?
      safe_join [ "One message arrived in ", by, clock(check.created_at), ", but #{number_with_delimiter failed} of the others failed again." ]
    end
  end

  def obstacle_in_words(cause, obstacle)
    case obstacle
    when :large then "Another try gets the same result, so postie makes none."
    when :over then "Nothing of it is left to send."
    when :checking then "A check runs already."
    when :paused then "#{cause.failing_connections.to_a.then { it.one? ? "#{it.sole.name} is" : "Every connection of these is" }} paused, and nothing goes out until someone resumes it."
    when :throttled then safe_join [ cause.target.name, " asked postie to wait until ", clock(cause.target.next_turn_at), ". Send #{cause.deliveries.failed.one? ? "it" : "them"} after that." ]
    end
  end

  # Whether the message is there is open, and it goes again. One that goes to another place now comes there once.
  def lost_answer_in_words(destination, target)
    if destination != target
      "The message may have arrived at #{destination.name} in a try that got no answer."
    elsif destination.class.ids?
      "The message may have arrived in a try that got no answer. " \
        "If it is sent again, it has the same ID, which marks it as a repeat."
    else
      "The message may have arrived in a try that got no answer. " \
        "If it is sent again, #{destination.who} may show it twice."
    end
  end

  # The same of deliveries that failed, or nil when each of them got an answer.
  def lost_answers_in_words(deliveries, target, one:)
    place = deliveries.may_have_arrived.last&.answer_lost_at

    if place && one
      lost_answer_in_words(place, target)
    elsif place
      some_lost_answers_in_words(place, target)
    end
  end

  def some_lost_answers_in_words(destination, target)
    if destination != target
      "Some messages may have arrived at #{destination.name} in tries that got no answer."
    elsif destination.class.ids?
      "Some messages may have arrived in tries that got no answer. " \
        "If they are sent again, they have the same IDs, which mark them as repeats."
    else
      "Some messages may have arrived in tries that got no answer. " \
        "If they are sent again, #{destination.who} may show them twice."
    end
  end

  def recovery_in_words(recovery)
    cause = recovery.cause
    arrived = "#{count_of(recovery.arrived, "delivery")} that had failed arrived." if recovery.arrived.positive?

    safe_join [ ("It was down for #{span cause.answered_at - cause.since}. " if recovery.back), arrived, " ", tag.span("Settled #{ago cause.settled_at}.") ]
  end

  # Of a person's click on Send again.
  def sent_in_words(sent, chosen, about:)
    left = chosen - sent

    if chosen.zero? then { alert: "Choose what to send again." }
    elsif sent.zero? then { alert: "Nothing went out. Someone else sent #{chosen == 1 ? "it" : "them"} again, or #{chosen == 1 ? "it arrived" : "they arrived"} meanwhile." }
    else { notice: [ "Sending #{count_of(sent, "delivery")} again#{", oldest first" if sent > 1}.", ("#{number_with_delimiter left} #{left == 1 ? "is" : "are"} not as you saw #{left == 1 ? "it" : "them"} any more, so postie left #{left == 1 ? "it" : "them"} alone." if left.positive?) ].compact.join(" "), about: }
    end
  end

  private
    def running_check_in_words(problem)
      one =
        if standstill
          "One message to #{problem.target.name} waits until postie sends again."
        else
          "postie is sending one message to #{problem.target.name}."
        end
      others = "The others follow once it arrived." if problem.cause.candidates.many?

      [ one, others ].compact.join(" ")
    end

    def nothing_else_in_words(check)
      if check.messages_tried > 1
        "postie tried #{check.messages_tried} messages, and nothing else went out."
      else
        "Nothing else went out."
      end
    end

    # Since when it is so. Of what failed, also where it came from, and what that is when another sentence stands before.
    def problem_facts(problem, named:)
      if problem.state == :down
        tried_for = [ Delivery::GIVE_UP_AFTER, Event::KEPT_FOR ].min

        safe_join [
          "Down since ",
          clock(problem.target.failing_since),
          ". postie tries the oldest every #{Destination::TRY_EVERY.inspect}, " \
            "and gives up on one #{tried_for.inspect} after it came."
        ]
      else
        came = "#{named ? count_of(problem.failed, "delivery") : (problem.failed == 1 ? "It" : "They")} came from #{problem_sources(problem)}"
        newest = ago problem.newest.created_at
        going = " #{number_with_delimiter problem.going} more #{problem.going == 1 ? "is" : "are"} waiting again." if problem.going.positive?
        waiting = " #{number_with_delimiter problem.waiting} more #{problem.waiting == 1 ? "waits" : "wait"} for it." if problem.cause.outage? && problem.target.down? && problem.waiting.positive?

        safe_join [ *(problem.failed == 1 ? "#{came} #{newest}." : [ "#{came} since ", clock(problem.oldest_at), ", the newest #{newest}." ]), *going, *waiting ]
      end
    end

    def problem_sources(problem)
      few_names problem.connections.map { it.source.name }.uniq
    end

    # What to do about it, or nil when postie does all that can be done.
    def problem_advice(problem)
      cause = problem.cause
      return "#{cause.destination&.name || "The connection"} changed since then." if cause.editable && !cause.outage? && cause.repaired?
      return if cause.refusal? && says_repair?(problem.newest)

      case cause.reason
      when "credential" then "Give #{problem.target.name} one that works."
      when "setup" then "Repair it there or in postie."
      when "message" then "Change the connection so that it makes a message of #{it_or_them(problem)}."
      when "memory" then "Give postie's server more memory, then send #{it_or_them(problem)} again."
      when "large" then problem.failed == 1 ? "The page of the event downloads all of it." : "The page of each event downloads all of it."
      when "moved" then "It goes to #{problem.target.name} now. What failed at #{old_place(problem)} can go there too."
      when "outage" then OTHERS_FOLLOW if problem.target.down?
      end
    end

    def it_or_them(problem)
      problem.failed == 1 ? "it" : "them"
    end

    def says_repair?(delivery)
      attempt = delivery.attempts.last
      attempt.present? && attempt.destination.says_repair?(attempt)
    end

    # After a check that failed, the last try was at the new one.
    def old_place(problem)
      problem.newest.destination.then { it == problem.target ? "the old destination" : it.name }
    end

    def count_of(count, name)
      pluralize(number_with_delimiter(count), name)
    end

    # An error of a transform or a destination can end without a full stop.
    def sentence(text)
      text.end_with?(".") ? text : "#{text}."
    end

    # An answer has no verb, as "503 Service Unavailable". What came in its place is a sentence.
    def last_answer_of(destination, introduction)
      if destination.last_answer&.match?(/\A\d/)
        "#{introduction} #{destination.last_answer}."
      elsif destination.last_answer
        sentence(destination.last_answer)
      end
    end

    # A row says it once, so not when it says it of the message of a check already.
    def lost_answers_of(problem)
      unless problem.check&.may_have_arrived?
        lost_answers_in_words(problem.cause.deliveries.failed, problem.target, one: problem.failed == 1)
      end
    end
end
