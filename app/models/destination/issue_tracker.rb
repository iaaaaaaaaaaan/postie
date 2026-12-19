# A tracker, where an event becomes an issue. Later events with the same value comment on that issue, or close it.
#
# The answer to a request can get lost after the tracker did what it asked for. So every try looks first for what an
# earlier one made, by a mark that only postie can make and that is the same on every try. A look that fails ends the
# try, and the next one looks again.
module Destination::IssueTracker
  extend ActiveSupport::Concern
  include Destination::OverHttp

  SECRET = Rails.application.key_generator.generate_key("the marks of issues", 32)

  class_methods do
    def tracker? = true
    def threads? = true
  end

  def deliver(message)
    outcome = catch(:outcome) { act(message) }

    outcome.is_a?(Destination::Delivered) ? outcome.with(root: nil) : outcome # the issue is in the conversation already
  end

  # What the next try would do, without a look at the tracker.
  def preview(message)
    issue = known_issue(message)

    { **shown(issue ? request_to_follow_up(issue, message) : request_to_open(message)), about: { "In" => place, "This event" => move(issue, message) }, opens: issue.nil? }
  end

  private
    # Sends one of the requests of a try, whose root is then the answer. Only a good answer leads to the next request.
    def ask(request, shape = Hash, &accepts)
      outcome = outcome_of(request, &accepts)
      throw :outcome, outcome unless outcome.is_a?(Destination::Delivered)
      unreadable outcome unless outcome.root.is_a?(shape)

      outcome
    end

    # Such an answer says nothing about what is there, so postie makes nothing after it.
    def unreadable(outcome)
      throw :outcome, Destination::Retry.new(outcome.exchange.with(error: "postie could not read the answer of #{who}."), nil)
    end

    def already(outcome, what)
      outcome.with(exchange: outcome.exchange.with(error: "An earlier try had #{what} already."))
    end

    def root_in(body)
      JSON.parse(body.to_s)
    rescue JSON::ParserError, EncodingError
      nil
    end

    def read_limit = 32.megabytes # for a page of long issues

    def closing?(message) = message.payload["state"] == "closed"

    # What postie knows of a value: for each place, the issue there and what the next try has to know about this one.
    # A person can point the destination to another place, and back. postie forgets an issue only for a new one that is
    # there, since a tracker also answers "not found" when a token is wrong or a whole repository is closed.
    def places(message) = message.conversation&.root.to_h
    def known(message) = places(message).fetch(home, {})
    def known_elsewhere(message) = places(message).except(home).values
    def known_issue(message) = known(message).then { it if it["id"] }

    # nil forgets a thing.
    def remember(message, **things)
      conversation = message.conversation or return

      conversation.update!(root: places(message).merge(home => known(message).merge(things.stringify_keys).compact))
    end

    # The mark of an issue and of what one delivery wrote. An event without a value has an issue to itself.
    def issue_mark(message) = mark(message.conversation&.key || message.id)
    def own_mark(message) = mark(message.id)

    def mark(text)
      OpenSSL::HMAC.hexdigest("SHA256", SECRET, text)
    end

    # Goes on after "This event".
    def move(issue, message)
      value = message.payload["key"]

      if issue then "#{closing?(message) ? "closes" : "comments on"} #{name_of(issue)}."
      elsif value.blank? then "opens an issue#{" and closes it" if closing?(message)}."
      elsif closing?(message) then "opens an issue for #{value} and closes it, since there is none yet."
      else "opens an issue for #{value}. Later events with this value comment on it."
      end
    end
end
