module SubscriptionsHelper
  # What a person or the agent did with it, for one that has a hold of its own or ended.
  def subscription_badge(subscription)
    if subscription.refused?
      ui_badge "Refused", tone: :danger, icon: :x_circle
    elsif subscription.ended?
      ui_badge "Ended", tone: :neutral, icon: :minus_circle
    end
  end

  def subscription_in_words(subscription)
    who = subscription.decided_by&.email_address || "a person"
    asked = "Asked #{time_ago_in_words subscription.created_at} ago."

    if subscription.refused?
      "Refused by #{who} #{time_ago_in_words subscription.decided_at} ago. Nothing goes to it. The agent can ask again once you delete this."
    elsif subscription.ended? && subscription.waiting?
      "#{asked} It ended before anyone approved it."
    elsif subscription.ended?
      "Ended #{time_ago_in_words subscription.ends_at} ago, because the agent unsubscribed or did not renew it. The approval stays for this source and URL until you delete this."
    elsif subscription.approved?
      "Approved by #{who} #{time_ago_in_words subscription.decided_at} ago."
    else
      asked
    end
  end

  # What postie can do against a loop, in which an agent wakes itself up.
  def own_doings_in_words(source, agent)
    sender = source.sender

    if !sender&.says_who_acted?
      known = sender && sender != Source::Kind::GENERIC
      "postie cannot tell which events the agent caused itself, because #{known ? sender.title : "the sender"} does not say who acted."
    elsif agent.acts_as.present?
      "An event that #{sender.title} says #{agent.acts_as} caused never goes back to the agent."
    else
      "#{sender.title} says who acted. Fill in what the agent acts as, above, and an event that it caused never goes back to it."
    end
  end
end
