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

  # The list also says which connection misses a field. The page of a connection has an alert for that.
  def list_status(connection, backlog)
    status, lost = connection_status(connection, backlog), lost_fields.find { it.connection == connection }
    return status unless lost

    missing = link_to(missing_fields(lost), edit_connection_path(connection), data: { turbo_frame: "_top" }) + "."
    { status: :field_gone, label: gone_count(lost), **status.to_h, words: safe_join([ *status&.fetch(:words), missing ], " ") }
  end

  # A state and how many it is about.
  def status_label(status, count = nil)
    [ UiHelper::STATUSES.dig(status, :label), count ].compact.join(" · ")
  end

  def held_count(backlog)
    "#{number_with_delimiter backlog} held" if backlog.positive?
  end

  # What a person wants to know before they press Pause.
  def pause_hint
    "Pause holds new events here until you resume, each for up to #{Event::KEPT_FOR.inspect}. None is lost before that."
  end

  # Why postie did not take what a person saved.
  def refusal_in_words(connection)
    connection.errors[:base].first || why_choose_again(connection, :source) || why_choose_again(connection, :destination) ||
      "postie cannot save this flow. #{connection.errors.full_messages_for(:transform).to_sentence}"
  end

  # The source or the destination went while the person worked. Its list shows none then, because any other there would be one
  # that nobody chose, and the next save would take it.
  def why_choose_again(connection, name)
    return if (connection.errors.attribute_names & [ name, :"#{name}_id" ]).empty?

    if chosen = connection.public_send(name)
      "#{chosen.name} is about to be deleted. Choose another #{name}, or take that back first."
    elsif gone = Change.deleted.newest_first.find_by(subject_type: name.to_s.classify, subject_id: draft_fields["#{name}_id"])
      "#{gone.subject_name} was deleted. Choose another #{name}."
    else
      "Choose a #{name}."
    end
  end

  # What a new connection joins. On a narrow screen the lists of both are behind tabs.
  def ends_in_words
    if draft.source.nil?
      "Choose a source"
    elsif draft.destination.nil?
      "Choose a destination"
    else
      "#{draft.source.name} to #{draft.destination.name}"
    end
  end

  def resume_label(connection, backlog)
    backlog.positive? && !connection.destination.down? && !connection.destination.throttled? ? "Resume and send #{number_with_delimiter backlog}" : "Resume"
  end

  # Why a delivery waits or was skipped, or nil.
  def delivery_in_words(delivery)
    if delivery.pending?
      with_connection delivery, wait_in_words(delivery)
    elsif delivery.skip_reason
      with_connection delivery, delivery.skip_reason, event_id: delivery.event_id
    end
  end

  private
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
      else safe_join [ ("#{destination.name} answers again." if destination.catching_up?), wait == :retry ? "Next try: #{next_try(delivery)}." : turn_in_words(delivery) ].compact, " "
      end
    end

    # Nil when its state says it.
    def turn_in_words(delivery)
      return if delivery_status(delivery) == :on_its_way
      return "It is on its way." unless delivery.target.line?

      ahead = delivery.ahead

      ahead.zero? ? "It goes out next." : "#{pluralize(number_with_delimiter(ahead), "older delivery")} #{ahead == 1 ? "goes" : "go"} out before this one, #{pace(delivery.target)}."
    end

    def hold_in_words(hold, connection, backlog, counted:, answered:)
      destination, count = connection.destination, number_with_delimiter(backlog)
      last_answer = "Last answer #{destination.last_answer.delete_suffix(".")}." if destination.last_answer && !answered

      case hold
      when :paused
        waiting =
          case backlog
          when 0 then "New events wait here until you resume"
          when 1 then "1 delivery waits here, and new events join it"
          else "#{count} deliveries wait here, and new events join them"
          end

        "#{waiting}, each for up to #{Event::KEPT_FOR.inspect}."
      when :throttled
        "#{destination.name} asked postie to wait. #{count} waiting, sending again in #{distance_of_time_in_words Time.current, destination.next_turn_at, include_seconds: true}."
      when :down
        holding = "Holding #{count}." if backlog.positive? && !counted
        next_try = backlog.positive? ? "Trying the oldest every #{Destination::TRY_EVERY.inspect}." : "The next event tries it."
        safe_join [ destination.name, " down since ", clock(destination.failing_since), ". ", [ holding, next_try, last_answer ].compact.join(" ") ]
      when :catching_up
        "#{destination.name} answers again.#{" Sending the #{count} held, oldest first, #{pace(destination)}." if backlog.positive?}"
      when :retrying, :in_line
        if connection.in_line?(backlog)
          "#{count} waiting, sending #{pace(destination)}."
        else
          [ "#{number_with_delimiter retries(connection)} waiting for another try.", last_answer ].compact.join(" ")
        end
      end
    end

    def pace(destination)
      "up to #{destination.rate || Destination::CATCH_UP_RATE} a second"
    end
end
