# One event through a transform to a destination, now, as a delivery sends it. Each has an id of its own, so the other
# side does not take it for a repeat. postie keeps nothing of it but the issue that it opens in a tracker, since the next
# event with the same value belongs there.
class TestDelivery
  # A person waits for the answer, and the proxy in front of postie ends a request after 30 seconds.
  TIME_LIMIT = 20.seconds
  TURN_LIMIT = 3.seconds # for the messages that are on their way to the same issue

  Result = Data.define(:status, :title, :text, :answer) do
    def initialize(status:, title:, text:, answer: nil) = super
  end

  def initialize(destination:, event:, transform:)
    @destination, @event, @transform = destination, event, transform
  end

  def deliver
    case Transform.run(@transform, @event.envelope, @destination.kind, large: Transform.large?(@event.body.bytesize))
    in Transform::Sent(payload:, thread:) then Deadline.within(TIME_LIMIT) { post(payload, thread) }
    in Transform::Skipped then Result.new(status: "skip", title: "Nothing sent", text: "The transform skipped this event, so nothing went to #{@destination.name}.")
    in Transform::Failed(message:) then Result.new(status: "error", title: "The test failed", text: message)
    end
  rescue Destination::Unsendable => error
    Result.new(status: "error", title: "The test failed", text: error.message)
  rescue Timeout::Error
    Result.new(status: "error", title: "The test failed", text: "#{@destination.who.upcase_first} did not answer in time.")
  end

  private
    def post(payload, value)
      message = Destination::Message.new(id: "postie-test-#{SecureRandom.hex(8)}", payload:, event: @event, since: Time.current)
      outcome = join(value) { |conversation| send_out(message.with(conversation:)) }
      exchange = outcome.exchange
      answer = exchange.response_body.presence&.truncate(500)

      if outcome.is_a?(Destination::Delivered)
        Result.new(status: "send", title: "Test #{@destination.class.taken}", text: @destination.explain(exchange.response_code, exchange.response_body), answer:)
      elsif @destination.has_event?(message, exchange)
        Result.new(status: "skip", title: "Nothing #{@destination.class.taken}", text: "#{@destination.who.upcase_first} let postie in. It has this event at the same key already, and postie writes over nothing.")
      elsif exchange.error
        Result.new(status: "error", title: "The test failed", text: exchange.error)
      else
        Result.new(status: "error", title: "The test was refused", text: @destination.explain(exchange.response_code, exchange.response_body), answer:)
      end
    end

    # A delivery by mail waits for the server as long as Net::SMTP does, since a server can take a mail after postie has
    # left, and the next try would send it again. Here a person waits.
    def send_out(message)
      @destination.is_a?(Destination::Mail) ? Deadline.enforce { @destination.deliver(message) } : @destination.deliver(message)
    end

    def join(value, &)
      return yield(nil) unless @destination.class.tracker?

      connection = Connection.new(source: @event.source, destination: @destination, transform: @transform)
      Conversation.transaction do
        Conversation.lease_connection.execute "SET LOCAL lock_timeout = #{TURN_LIMIT.in_milliseconds.to_i}"
        Conversation.join(connection, value, &)
      end
    rescue ActiveRecord::LockWaitTimeout
      raise Destination::Unsendable, "Another message is on its way to the same issue. Try again in a moment."
    end
end
