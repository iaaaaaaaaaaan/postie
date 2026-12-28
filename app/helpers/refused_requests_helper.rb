module RefusedRequestsHelper
  def refused_requests_in_words(refusal)
    if refusal.passing.positive?
      can_come_in(refusal)
    else
      safe_join [ refused_lately(refusal), time_ago(refusal.newest.created_at), ". ", refusal.newest.reason ]
    end
  end

  def why_none_comes_in(refusal)
    none = refusal.count == 1 ? "It cannot come in now." : "None of them can come in now."
    safe_join [ none, refusal_advice(refusal.newest) ].compact, " "
  end

  def see_refused_requests(source, refusal)
    if refusal.count == 1
      ui_button "See it", href: source_refused_request_path(source, refusal.newest)
    else
      ui_button "See all #{refused_count refusal}", href: source_refused_requests_path(source)
    end
  end

  def refused_request_title(refused_request)
    state = refused_request.passes? ? "Passes now" : "Fails now"

    safe_join [
      tag.span(received_at(refused_request), class: "note"),
      ui_status(refused_request_status(refused_request), state),
      tag.span(refused_request.reason)
    ], " "
  end

  def refused_request_status(refused_request)
    refused_request.passes? ? :passes : :fails
  end

  def received_at(refused_request)
    shown_time refused_request.created_at, :date_and_second
  end

  private
    def can_come_in(refusal)
      how_many = "#{refusal.passing} of #{refused_count refusal} can come in now."
      become = refusal.passing == 1 ? "It becomes an event." : "They become events, oldest first."
      rest = "The ones that still fail stay here." if refusal.passing < refusal.count

      [ how_many, become, rest ].compact.join(" ")
    end

    def refused_lately(refusal)
      if refusal.count == 1
        "1 in the last 7 days, "
      else
        "#{refused_count refusal} in the last 7 days, the newest "
      end
    end

    def refusal_advice(refused_request)
      if refused_request.check_of
        "It was a check of the URL, not a webhook."
      else
        advice_on_status(refused_request)
      end
    end

    def advice_on_status(refused_request)
      case refused_request.status
      when 401
        advice_on_signature(refused_request)
      when 413
        "postie keeps only the headers of a body this large."
      when 415
        "Ask the sender for JSON, form fields or plain text."
      end
    end

    def advice_on_signature(refused_request)
      checker = refused_request.source.checker

      if refused_request.reason == Source::Intake::MISMATCH
        "If the sender signs with a secret of its own, paste it in the signature check."
      elsif checker&.guide && checker.signature.missing_from(refused_request.headers)
        safe_join [
          "The sender may not follow ", guide_to(checker), ". If it does not, turn the signature check off."
        ]
      elsif checker&.form
        "If it came from another repository, give that repository the signing secret too."
      end
    end
end
