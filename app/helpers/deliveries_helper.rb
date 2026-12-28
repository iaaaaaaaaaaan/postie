module DeliveriesHelper
  def delivery_story(delivery)
    outcome = [ last_error_in_words(delivery), (delivery_in_words(delivery) unless delivery.going_again?) ]
    decision = decision_in_words(delivery) unless told_by_its_tries?(delivery)
    in_order = sent_again_before_the_outcome?(delivery) ? [ decision, *outcome ] : [ *outcome, decision ]

    safe_join([ *in_order, lost_answer_of(delivery) ].compact, " ").presence
  end

  def tries_by_answer(delivery)
    delivery.attempts.slice_when do |earlier, later|
      sent_again_with?(delivery, later) || !later.same_answer?(earlier)
    end.to_a
  end

  def kept_tries_in_words(deliveries)
    if deliveries.any? { |delivery| delivery.attempts.size > Attempt::KEPT }
      "postie keeps the last #{Attempt::KEPT} tries of each delivery, and the last one that got no answer."
    else
      "postie keeps the last #{Attempt::KEPT} tries of each delivery."
    end
  end

  def sent_again_with?(delivery, attempt)
    told_by_its_tries?(delivery) && attempt == delivery.first_try_again
  end

  def repair_label(cause)
    if cause.destination
      "Edit #{cause.destination.name}"
    else
      "Edit the connection"
    end
  end

  def send_again_label(delivery)
    if delivery.moved?
      "Send to #{delivery.target.name}"
    else
      "Send again"
    end
  end

  def mark_as_not_needed(delivery)
    {
      href: delivery_dismissal_path(delivery),
      method: :post,
      aria: { label: "Mark as not needed at #{delivery.place.name}" }
    }
  end

  def other_way_out(delivery)
    if delivery.failed?
      { label: "Mark as not needed", **mark_as_not_needed(delivery) }
    else
      { label: "See #{delivery.connection.name}", href: edit_connection_path(delivery.connection) }
    end
  end

  def sent_again_by(delivery)
    by = delivery.resent_by&.name || "someone who is not here any more"

    if delivery.first_try_again.sent_at - delivery.resent_at > 1.minute
      safe_join [ "sent again by ", by, " at ", clock(delivery.resent_at) ]
    else
      "sent again by #{by}"
    end
  end

  private
    def told_by_its_tries?(delivery)
      !delivery.dismissed? && delivery.cause&.refusal? &&
        (delivery.going_again? || delivery.first_try_again.present?)
    end

    def sent_again_before_the_outcome?(delivery)
      delivery.resent_at.present? && !delivery.dismissed?
    end

    def last_error_in_words(delivery)
      sentence(delivery.last_error) if delivery.last_error
    end

    def decision_in_words(delivery)
      if delivery.dismissed?
        dismissed_in_words(delivery)
      elsif delivery.going_again?
        safe_join [ "Sent again at ", clock(delivery.resent_at), "." ]
      elsif delivery.resend_of_id
        safe_join [
          who_did(delivery.resent_by), " sent the event once more at ", clock(delivery.resent_at),
          ", after it had arrived."
        ]
      elsif delivery.resent_at
        safe_join [ who_did(delivery.resent_by), " sent it again at ", clock(delivery.resent_at), "." ]
      end
    end

    def dismissed_in_words(delivery)
      if delivery.dismissed_by
        safe_join [
          who_did(delivery.dismissed_by), " marked it as not needed at ", clock(delivery.dismissed_at), "."
        ]
      else
        "Its sender sent the event again, and that copy counts instead."
      end
    end

    def lost_answer_of(delivery)
      place = delivery.answer_lost_at if delivery.failed? || delivery.pending?
      lost_answer_in_words(place, delivery.target) if place
    end

    def who_did(user)
      user&.name || "Someone who is not here any more"
    end
end
