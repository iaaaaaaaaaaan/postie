module ConnectionsHelper
  # How a connection does: what failed there, and then why its other deliveries wait. Nil when they go out as they come.
  def connection_status(connection, backlog)
    trouble = troubles.find { it.connection == connection && it.failed.positive? } or return hold_status(connection, backlog)

    hold = hold_status(connection, backlog, counted: false)
    waiting = [ tag.strong("#{status_label hold[:status]}:"), hold[:words] ] if hold
    { status: :failing, label: status_label(:failing, "#{number_with_delimiter trouble.failed} failed"), words: safe_join([ *failures_in_words(connection), *waiting ], " ") }
  end

  # Why the deliveries of a connection wait, with how many wait, or nil when none has to. The words leave out what its label has
  # counted beside them, and the last answer of its destination where that stands there already.
  def hold_status(connection, backlog, counted: true, answered: false)
    hold = connection.wait(backlog, retrying: retries(connection)) or return

    { status: hold, label: status_label(hold, held_count(backlog)), words: hold_in_words(hold, connection, backlog, counted:, answered:) }
  end

  # The list also says which connection reads a field that is gone. The page of a connection has an alert for that.
  def list_status(connection, backlog)
    status, lost = connection_status(connection, backlog), lost_by_connection[connection]
    return status unless lost

    missing = link_to(missing_fields(lost, connection.source), edit_connection_path(connection), data: { turbo_frame: "_top" }) + "."
    { status: :field_gone, label: gone_count(lost), **status.to_h, words: safe_join([ *status&.fetch(:words), missing ], " ") }
  end

  # A state and how many it is about.
  def status_label(status, count = nil)
    [ UiHelper::STATUSES.dig(status, :label), count ].compact.join(" · ")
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
    "Pause holds new events here until you resume, each for up to #{Event::KEPT_FOR.inspect}. None is lost before that."
  end

  # A button of the editor, which is off until the editor has an event to send.
  def send_test(in_menu: false)
    { disabled: true, title: "Sends the selected event for real, through the transform as it is here", data: { transform_editor_target: "test", action: menu_action("transform-editor#sendTest", in_menu:) } }
  end

  # A narrow screen shows one pane of the editor at a time. At first that is the one with what is wrong, or for a new connection
  # the one where a person says which events it is about.
  def first_pane(connection)
    if end_refused?(connection, :source) then :input
    elsif end_refused?(connection, :destination) then :output
    elsif connection.new_record? && connection.errors.none? then :input
    else :flow
    end
  end

  # What postie says when it refuses the source or the destination that a person chose, which went while they worked. Its list
  # shows none then, because any other there would be one that nobody chose, and the next Save would take it.
  def why_choose_again(connection, name)
    return unless end_refused?(connection, name)

    chosen, id = connection.public_send(name), connection["#{name}_id"]
    if chosen then "#{chosen.name} is about to be deleted. Choose another #{name}, or take that back first."
    elsif id then "#{Change.newest_first.find_by(subject_type: name.to_s.classify, subject_id: id)&.subject_name || "This #{name}"} was deleted. Choose another #{name}."
    else "Choose a #{name}."
    end
  end

  # What a new connection joins, for where its panes are behind tabs, which show one end at a time. The editor says so again for
  # each choice.
  def ends_in_words(connection)
    open = %i[ source destination ].find { end_refused?(connection, it) }
    open ? "Choose a #{open}" : connection.name
  end

  def resume_label(connection, backlog)
    backlog.any? && !connection.destination.down? && !connection.destination.throttled? ? "Resume and send #{number_with_delimiter backlog.count}" : "Resume"
  end

  # Why a delivery waits or was skipped, or that its message had more events than this one, or nil.
  def delivery_in_words(delivery)
    if delivery.pending?
      with_connection delivery, wait_in_words(delivery)
    elsif delivery.skip_reason
      with_connection delivery, delivery.skip_reason, event_id: delivery.event_id
    elsif (others = delivery.others_in_message).positive?
      "It went out in one message with #{pluralize(others, "other event")}."
    end
  end

  private
    def end_refused?(connection, name)
      connection.errors.include?(name) || connection.errors.include?(:"#{name}_id")
    end

    # How many of its deliveries wait for another try.
    def retries(connection)
      troubles.find { it.connection == connection }&.retrying.to_i
    end

    # Words about a delivery, and the way to the flow behind it, which can show what it does with an event.
    def with_connection(delivery, words, event_id: nil)
      safe_join [ words.presence, safe_join([ "See ", link_to(delivery.connection.name, edit_connection_path(delivery.connection, event_id:)), "." ]) ].compact, " "
    end

    def wait_in_words(delivery)
      destination = delivery.target

      case wait = delivery.wait
      when :paused then "Its connection is paused, so it waits until someone resumes it, or until the event is #{Event::KEPT_FOR.inspect} old."
      when :throttled then safe_join [ destination.name, " asked postie to wait until ", clock(destination.next_turn_at), "." ]
      when :down then safe_join [ destination.name, " has been down since ", clock(destination.failing_since), ". postie tries the oldest delivery every #{Destination::TRY_EVERY.inspect}, and sends the others once one gets through." ]
      else safe_join [ ("#{destination.name} answers again." if destination.catching_up?), wait.in?(%i[ burst retry ]) ? next_try_in_words(delivery, wait) : turn_in_words(delivery) ].compact, " "
      end
    end

    # Nil when its state says it.
    def turn_in_words(delivery)
      return if delivery_status(delivery) == :on_its_way
      return "It is on its way." unless delivery.target.line?

      ahead = delivery.ahead

      ahead.zero? ? "It goes out next." : "#{pluralize(number_with_delimiter(ahead), "older delivery")} #{ahead == 1 ? "goes" : "go"} out before this one, #{pace(delivery.target)}."
    end

    def next_try_in_words(delivery, wait)
      time = wait == :burst ? [ "It goes out at ", clock(delivery.next_attempt_at) ] : [ "Next try: ", next_try(delivery) ]

      safe_join [ *time, (", in one message with the rest of its burst" if delivery.bundle_at && delivery.connection.bundles?), "." ]
    end

    def hold_in_words(hold, connection, backlog, counted:, answered:)
      destination, count = connection.destination, number_with_delimiter(backlog.count)
      last_answer = "Last answer #{destination.last_answer.delete_suffix(".")}." if destination.last_answer && !answered

      case hold
      when :paused
        waiting =
          case backlog.count
          when 0 then "New events wait here until you resume"
          when 1 then "1 delivery waits here, and new events join it"
          else "#{count} deliveries wait here, and new events join them"
          end

        "#{waiting}, each for up to #{Event::KEPT_FOR.inspect}."
      when :throttled
        "#{destination.name} asked postie to wait. #{count} waiting, sending again in #{distance_of_time_in_words Time.current, destination.next_turn_at, include_seconds: true}."
      when :down
        holding = "Holding #{count}." if backlog.any? && !counted
        next_try = backlog.any? ? "Trying the oldest every #{Destination::TRY_EVERY.inspect}." : "The next event tries it."
        safe_join [ destination.name, " down since ", clock(destination.failing_since), ". ", [ holding, next_try, last_answer ].compact.join(" ") ]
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

    def pace(destination)
      rate = destination.rate || Destination::CATCH_UP_RATE

      rate < 1 ? "up to #{(rate * 60).round} a minute" : "up to #{rate} a second"
    end
end
