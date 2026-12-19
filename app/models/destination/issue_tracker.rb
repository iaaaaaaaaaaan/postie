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

    def known_issue(message) = message.conversation&.root&.dig("issue")

    # Keeps what the next try and the next event need to know. nil forgets a thing.
    def remember(message, **things)
      conversation = message.conversation or return

      conversation.update!(root: conversation.root.to_h.merge(things.stringify_keys).compact)
    end

    # The mark of an issue and of what one delivery wrote. An event without a value has an issue to itself.
    def issue_mark(message) = mark(message.conversation&.key || message.id)
    def own_mark(message) = mark(message.id)

    def mark(text)
      OpenSSL::HMAC.hexdigest("SHA256", SECRET, text)
    end

    def move(issue, message)
      value = message.payload["key"]

      if issue then "#{closing?(message) ? "Closes" : "Comments on"} #{name_of(issue)}."
      elsif value.blank? then "Opens an issue#{" and closes it" if closing?(message)}."
      elsif closing?(message) then "Opens an issue for #{value} and closes it, since there is none yet."
      else "Opens an issue for #{value}. Later events with this value comment on it."
      end
    end
end
