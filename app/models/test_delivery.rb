# One event through a transform to a destination, now, as a delivery sends it. Each has an id of its own, so the other
# side does not take it for a repeat. postie keeps nothing of it.
class TestDelivery
  # A person waits for the answer, and the proxy in front of postie ends a request after 30 seconds.
  TIME_LIMIT = 20.seconds

  Result = Data.define(:status, :title, :text, :answer) do
    def initialize(status:, title:, text:, answer: nil) = super
  end

  def initialize(destination:, event:, transform:)
    @destination, @event, @transform = destination, event, transform
  end

  def deliver
    case Transform.run_event(@transform, @event, @destination.kind)
    in Transform::Sent(payload:) then Deadline.within(TIME_LIMIT) { post(payload) }
    in Transform::Skipped then Result.new(status: "skip", title: "Nothing sent", text: "The transform skipped this event, so nothing went to #{@destination.name}.")
    in Transform::Failed(message:) then Result.new(status: "error", title: "The test failed", text: message)
    end
  rescue Destination::Unready => error
    Result.new(status: "error", title: "The test failed", text: error.message)
  end

  private
    def post(payload)
      message = Destination::Message.new(id: "postie-test-#{SecureRandom.hex(8)}", payload:, event: @event)
      outcome = @destination.deliver(message)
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
