module CausesHelper
  LOOKS = {
    failing: { tone: :danger, icon: :x_circle },
    down: { tone: :warning, icon: :refresh },
    going: { tone: :info, icon: :refresh }
  }.freeze

  # A wall of cards would push the events off the screen, so the others are links. What needs a person has a card first.
  CARDS = 3

  def problems_in_cards(problems, chosen)
    problems.min_by(CARDS) { [ it.cause == chosen ? 0 : 1, it.state == :going ? 1 : 0, it.cause.id ] }
  end

  # The card whose button is what to do now. The others wait for their turn, and what is down gets tries by itself.
  def first_to_send(problems)
    problems.sort_by { it.cause.id }.find { it.state == :failing && !it.checking? && it.obstacle.nil? }
  end

  def problem_title(problem)
    cause, name = problem.cause, problem.target.name
    return "Sending #{number_with_delimiter problem.going} to #{name} again" if problem.state == :going

    case cause.reason
    when "credential" then "#{name} refuses postie's credential"
    when "setup" then "#{name} does not take what postie sends"
    when "outage" then problem.target.down? ? "#{name} is down" : "#{name} was down too long"
    when "message" then "#{cause.connection.name} cannot send some events"
    when "large" then "#{cause.connection.name} cannot send events this large"
    when "moved" then "#{cause.connection.name} has not sent what failed before it came here"
    end
  end

  # The destination, which a narrow navigation has to show, and the source when only that one is affected.
  def problem_place(problem)
    problem.cause.connection ? "#{problem.target.name} from #{problem.cause.connection.source.name}" : problem.target.name
  end

  def problem_count(problem)
    case problem.state
    when :failing then "#{number_with_delimiter problem.failed} failed"
    when :down then "#{number_with_delimiter problem.waiting} held"
    when :going then "#{number_with_delimiter problem.going} on the way"
    end
  end

  # For what the deliveries of a connection failed, each with the way to its card and its events on the wire.
  def failures_in_words(connection)
    @failed_for ||= Delivery.failed.distinct.pluck(:connection_id, :cause_id).to_set

    problems.select { @failed_for.include?([ connection.id, it.cause.id ]) }.map do |problem|
      link_to(problem_title(problem), root_path(cause_id: problem.cause, anchor: dom_id(problem.cause)), data: { turbo_frame: "_top" }) + "."
    end
  end

  # What happened, since when, and to how many.
  def problem_facts(problem)
    if problem.state == :down
      safe_join [ "Down since ", clock(problem.target.failing_since), ". #{count_of(problem.waiting, "delivery")} #{problem.waiting == 1 ? "waits" : "wait"} for it. ",
        "postie tries the oldest every #{Destination::TRY_EVERY.inspect}, and gives up on one #{Delivery::GIVE_UP_AFTER.inspect} after it came." ]
    else
      newest = problem.newest.updated_at
      since = [ " since ", clock(problem.cause.since), ", the newest #{ago newest}" ] if problem.failed > 1

      more = " #{number_with_delimiter problem.going} more #{problem.going == 1 ? "is" : "are"} on the way again." if problem.going.positive?

      safe_join [ tag.strong("#{count_of(problem.failed, "delivery")} failed"), *(since || " #{ago newest}"), ".", *affected(problem), *more ]
    end
  end

  # What the newest failure says about itself.
  def problem_answer(problem)
    return last_answer_of(problem.target) if problem.state == :down

    delivery, attempt = problem.newest, problem.newest_attempt
    [ delivery.last_error, (problem_complaint(delivery, attempt) if attempt) ].compact.join(" ")
  end

  # What to do about it. Nothing when postie does all that can be done.
  def problem_advice(problem)
    case problem.cause.reason
    when "credential" then "#{problem.target.class.sign_in || "Give #{problem.target.name} one that works."} Another try with this one gets the same answer, so postie makes none."
    when "setup" then "Repair it there or in postie. Another try gets the same answer, so postie makes none."
    when "message" then message_advice(problem)
    when "large" then problem.failed == 1 ? "The page of the event downloads all of it." : "The page of each event downloads all of it."
    when "moved" then "It goes to #{problem.target.name} now. What failed at the old destination can go there too."
    when "outage" then problem.target.down? ? "Once one message gets through, the others follow by themselves." : (lost_answer(problem) unless problem.check&.may_have_arrived?)
    end
  end

  def problem_repair(problem)
    destination, connection = problem.cause.destination, problem.cause.connection

    if destination && !(problem.cause.credential? && destination.class.sign_in)
      ui_button "Edit #{destination.name}", href: edit_destination_path(destination)
    elsif problem.cause.message?
      ui_button "Edit the connection", href: edit_connection_path(connection)
    end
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

  # The end of a card: what a check finds or found, why none can go out now, or what one would do. Why none can go out does
  # not take the place of a check whose message may have arrived.
  def problem_verdict(problem)
    return check_in_words(problem) if problem.checking?
    return safe_join([ (check_in_words(problem) if problem.check&.may_have_arrived?), obstacle_in_words(problem.cause, problem.obstacle) ].compact, " ") if problem.obstacle

    check_in_words(problem) || check_in_advance(problem)
  end

  # How the others go, after one of them did or because a person chose them.
  def going_in_words(problem)
    "#{"One message arrived. " if problem.check&.arrived?}#{problem.going == 1 ? "This one goes out next" : "These go out oldest first, #{pace problem.target}"}."
  end

  def check_in_words(problem)
    check = problem.check or return
    by = "the check that #{check.user.name} started at "

    if check.running?
      "postie is sending one message to #{problem.target.name}.#{" The others follow once it arrived." if problem.cause.followers.many?}"
    elsif check.error
      safe_join [ tag.strong("The check failed"), " at ", clock(check.ended_at), ". ", sentence(check.error), " ", lost_answer(problem, check:), ("Nothing else went out." if problem.failed > 1) ]
    elsif (failed = problem.failed_since_check).positive?
      safe_join [ "One message arrived in ", by, clock(check.created_at), ", but #{number_with_delimiter failed} of the others failed again." ]
    end
  end

  def obstacle_in_words(cause, obstacle)
    case obstacle
    when :large then "Another try gets the same result, so postie makes none."
    when :over then "Nothing of it is left to send."
    when :checking then "A check runs already."
    when :paused then "#{cause.failing_connections.one? ? "#{cause.failing_connections.sole.name} is" : "Every connection of these is"} paused, and nothing goes out until someone resumes it."
    when :throttled then safe_join [ cause.target.name, " asked postie to wait until ", clock(cause.target.next_turn_at), ". Send #{cause.deliveries.failed.one? ? "it" : "them"} after that." ]
    end
  end

  # After an answer that never came, whether the message is there is open.
  def lost_answer_in_words(destination)
    if destination.class.ids?
      "It may have arrived all the same. It goes again with the same ID, which marks it as a repeat."
    else
      "It may have arrived all the same, and then #{destination.who} shows it twice once it goes again."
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
    def message_advice(problem)
      stopped = problem.out_of_memory

      if stopped.zero? then "Change the connection so that it makes a message of #{problem.failed == 1 ? "it" : "them"}. Another try gets the same result, so postie makes none."
      elsif stopped == problem.failed then "Give postie's server more memory, then send #{stopped == 1 ? "it" : "them"} again. postie makes no other try by itself."
      else
        others = problem.failed - stopped
        "Give postie's server more memory for #{stopped == 1 ? "the delivery" : "the #{number_with_delimiter stopped} deliveries"} that it stopped, " \
          "and change the connection so that it makes a message of the other #{others == 1 ? "one" : number_with_delimiter(others)}. postie makes no other try by itself."
      end
    end

    def check_in_advance(problem)
      "One goes first. Once it arrived, #{problem.failed == 2 ? "the other follows" : "the other #{number_with_delimiter problem.failed - 1} follow, oldest first, #{pace problem.target}"}." if problem.failed > 1
    end

    def count_of(count, name)
      pluralize(number_with_delimiter(count), name)
    end

    def affected(problem)
      return if problem.connections.one? || problem.cause.connection

      sources = problem.connections.map { it.source.name }.uniq
      more = sources.size - Wire::Problem::NAMED

      [ " They came from #{(sources.first(Wire::Problem::NAMED) + (more.positive? ? [ "#{more} more" ] : [])).to_sentence}." ]
    end

    def problem_complaint(delivery, attempt)
      attempt.error.presence&.then { sentence(it) } || delivery.destination.explain(attempt.response_code, attempt.response_body)
    end

    # An error of a transform or a destination can end without a full stop.
    def sentence(text)
      text.end_with?(".") ? text : "#{text}."
    end

    def last_answer_of(destination)
      "Its last answer was #{destination.last_answer.delete_suffix(".")}." if destination.last_answer
    end

    # Of any try of the newest failure, or of the message of a check. A card says it once: after a check failed, for its
    # message, if that may have arrived, and else for the newest failure.
    def lost_answer(problem, check: nil)
      "#{lost_answer_in_words(problem.target)} " if check ? check.answer_lost? : problem.newest&.answer_lost?
    end
end
