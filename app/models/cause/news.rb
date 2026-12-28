# The words for people who hear of a cause, on the wire or in an alert. The wire says more: the code of an answer, how
# many messages failed, and how to repair it.
class Cause::News
  KEPT = "postie keeps what fails for #{Event::KEPT_FOR.inspect}."
  NOTHING_TO_REPAIR = "There is nothing to repair in postie."

  def initialize(cause)
    @cause = cause
  end

  def when_new
    {
      title: @cause.title,
      sentences:,
      link_text: @cause.editable && !@cause.outage? ? "Repair it in postie" : "See it in postie",
      url: Rails.application.routes.url_helpers.wire_url(@cause.project, cause_id: @cause, anchor: "cause_#{@cause.id}")
    }
  end

  def when_over
    arrived = @cause.deliveries.delivered.count

    if arrived.positive?
      { good: true, title: delivers_again, sentences: [ arrivals(arrived) ] }
    elsif outage_alone? && @cause.answered_at?
      when_it_answers_again
    else
      { good: true, title: "Nothing is left to do for #{name}", sentences: [ nothing_waits ] }
    end
  end

  def delivers_again
    "#{name} delivers again"
  end

  def downtime
    "It was down for #{helpers.span(@cause.answered_at - @cause.since)}."
  end

  def arrivals(count)
    "#{helpers.pluralize(helpers.number_with_delimiter(count), "message")} that had failed arrived."
  end

  private
    def name
      @cause.place.name
    end

    def sentences
      case @cause.reason
      when "credential", "setup", "message"
        [ *fault, "#{KEPT} After the repair, send it again with one press." ]
      when "memory"
        [ *fault, "#{KEPT} Give its server more memory, and then send it again with one press." ]
      when "large"
        [ *fault, "#{NOTHING_TO_REPAIR} The page of the event downloads all of it." ]
      when "outage"
        @cause.target.down? ? [ outage, *nothing_to_repair ] : [ *fault, "#{KEPT} Send it again once #{name} answers." ]
      else
        raise ArgumentError, "no news of #{@cause.reason}"
      end
    end

    # Why the newest failed: that it made no message, or what the answer means. Nil when postie did not keep the answer.
    def fault
      delivery = @cause.deliveries.failed.last

      if delivery.last_error
        helpers.sentence(delivery.last_error)
      elsif @cause.message?
        "#{@cause.target.name} does not take one of its messages."
      else
        delivery.attempts.last&.fault_in_words
      end
    end

    def outage
      last_answer = helpers.last_answer_of(@cause.target, "Its last answer was")
      tries = "postie tries it every #{Destination::TRY_EVERY.inspect}, and sends what waits once it answers."

      [ last_answer, tries ].compact.join(" ")
    end

    # Without an answer, the URL can be wrong.
    def nothing_to_repair
      NOTHING_TO_REPAIR if @cause.target.last_answer&.match?(/\A5\d\d\b/)
    end

    # Whether nothing failed, because postie did not give up on a message.
    def outage_alone?
      @cause.outage? && @cause.deliveries.none?
    end

    def when_it_answers_again
      if @cause.target.throttled?
        sentence = "#{downtime} It asked postie to wait, and gets what waited after that."
        { good: true, title: "#{name} answers again", sentences: [ sentence ] }
      else
        { good: true, title: delivers_again, sentences: [ "#{downtime} What waited goes out now." ] }
      end
    end

    def nothing_waits
      if outage_alone?
        "It was down, and no message goes there now."
      else
        "No message that failed waits there any more."
      end
    end

    def helpers
      ApplicationController.helpers
    end
end
