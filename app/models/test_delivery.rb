# One event through a transform to a destination, now, as a delivery sends it. Nothing of it is kept, and
# each has an id of its own, so the other side does not take it for a repeat.
class TestDelivery
  Result = Data.define(:status, :title, :text, :answer) do
    def initialize(status:, title:, text:, answer: nil) = super
  end

  def initialize(destination:, event:, transform:, subscription: nil)
    @destination, @event, @transform, @subscription = destination, event, transform, subscription
  end

  def deliver
    if (reason = not_for_the_agent)
      return Result.new(status: "skip", title: "Nothing sent", text: reason)
    end

    case Transform.run(@transform, @event.envelope, @destination.kind)
    in Transform::Sent(payload:) then post(payload)
    in Transform::Skipped then Result.new(status: "skip", title: "Nothing sent", text: "The transform skipped this event, so nothing went to #{@destination.name}.")
    in Transform::Failed(message:) then Result.new(status: "error", title: "The test failed", text: message)
    end
  rescue Destination::Unsendable => error
    Result.new(status: "error", title: "The test failed", text: error.message)
  end

  private
    def not_for_the_agent
      if @subscription&.waiting?
        "Nothing goes to #{@destination.name} before you approve its subscription."
      else
        @subscription&.turns_away(@event)
      end
    end

    def post(payload)
      outcome = @destination.deliver(Destination::Message.new(id: "postie-test-#{SecureRandom.hex(8)}", payload:, event: @event, subscription: @subscription, test: true))
      exchange = outcome.exchange
      answer = exchange.response_body.presence&.truncate(500)

      if outcome.is_a?(Destination::Delivered)
        Result.new(status: "send", title: "Test #{@destination.class.taken}", text: @destination.explain(exchange.response_code, exchange.response_body), answer:)
      elsif exchange.error
        Result.new(status: "error", title: "The test failed", text: exchange.error)
      else
        Result.new(status: "error", title: "The test was refused", text: @destination.explain(exchange.response_code, exchange.response_body), answer:)
      end
    end
end
