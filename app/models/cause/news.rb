# What an alert says of a cause. The wire says more: the code of an answer, how many messages failed, and how to repair
# it.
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
      { good: true, title: "#{name} delivers again", sentences: [ "#{messages(arrived)} that had failed arrived." ] }
    elsif outage_alone? && @cause.answered_at?
      sentence = [ downtime, what_goes_out_now ].compact.join(" ")
      { good: true, title: "#{name} delivers again", sentences: [ sentence ] }
    else
      { good: true, title: "Nothing is left to do for #{name}", sentences: [ nothing_waits ] }
    end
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
        @cause.target.down? ? [ outage, NOTHING_TO_REPAIR ] : [ *fault, "#{KEPT} Send it again once #{name} answers." ]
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

    # Whether nothing failed, because postie did not give up on a message.
    def outage_alone?
      @cause.outage? && @cause.deliveries.none?
    end

    def downtime
      "It was down for #{helpers.span(@cause.answered_at - @cause.since)}."
    end

    def what_goes_out_now
      count = waited_for_answer.count

      if count == 1
        "The message that waited goes out now."
      elsif count.positive?
        "The #{messages(count)} that waited go out now."
      end
    end

    def nothing_waits
      if outage_alone?
        "It was down, and no message goes there now."
      else
        "No message that failed waits there any more."
      end
    end

    # Without the one that got the answer.
    def waited_for_answer
      answered_at = @cause.answered_at
      went_or_go = Delivery.waiting.or(Delivery.where("delivered_at > ?", answered_at))
      went_or_go.where(
        connection: @cause.destination.connections,
        created_at: (@cause.since - Delivery::GIVE_UP_AFTER)..answered_at
      )
    end

    def messages(count)
      helpers.pluralize(helpers.number_with_delimiter(count), "message")
    end

    def helpers
      ApplicationController.helpers
    end
end
