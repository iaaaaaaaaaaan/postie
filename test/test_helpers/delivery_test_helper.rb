module DeliveryTestHelper
  def connect(source, name = "deploys")
    destination = Destination::Slack.create!(project: source.project, name:, webhook_url: "http://127.0.0.1:9/a")
    Connection.create!(source:, destination:, transform: sending("Hello"))
  end

  # An event with what became of it on each connection, such as { connection => :failed }. A try that is not over is :retrying.
  def receive_event(source, outcomes = {}, body: "{}", at: Time.current, **attributes)
    source.events.create!(body:, headers: {}, created_at: at, **attributes).tap do |event|
      event.deliveries.destroy_all
      outcomes.each do |connection, outcome|
        status = { retrying: :pending, queued: :pending }.fetch(outcome, outcome)
        delivered_at = 1.day.ago if outcome == :delivered
        delivery = event.deliveries.create!(connection:, status:, created_at: at, next_attempt_at: 5.minutes.from_now, delivered_at:)
        next if outcome.in?(%i[ queued skipped ])

        answer = { delivered: [ 200, "ok" ], failed: [ 404, "no_service" ], retrying: [ 503, "busy" ] }.fetch(outcome)
        delivery.attempts.create!(sent_at: at, duration: 81, request_body: "{}", response_code: answer.first, response_body: answer.last)
        fail_as_postie_does(delivery) if delivery.failed?
      end
    end
  end

  # A delivery on a connection of its own, with the tries that it had.
  def create_delivery(event, status, attempts = [], name: "deploys", **)
    delivery = event.deliveries.create!(connection: connect(event.source, name), status:, **)
    attempts.each do |attempt|
      delivery.attempts.create!(sent_at: Time.current, duration: 212, request_body: '{"text":"Hello"}', **attempt)
    end
    delivery
  end

  # What a try is after a request that nobody answered.
  def no_answer(who = "Slack")
    { response_code: nil, response_body: nil, error: "#{who} did not answer in time.", answer_lost: true }
  end

  # A field that the message of a connection uses, and that some kinds of events stopped having.
  def lose(connection, path, topics: [ "push" ], since: 3.hours.ago, **)
    connection.lost_fields.create!(path:, topics:, since:, **)
  end

  # After the last answer to it, or for the error that it has. Gives it back.
  def fail_as_postie_does(delivery)
    if delivery.last_error == Delivery::GAVE_UP
      delivery.send(:fail_for, :outage, delivery.last_error)
    elsif delivery.last_error || delivery.attempts.none?
      delivery.send(:fail_for, :message, delivery.last_error)
    else
      delivery.send(:keep, Destination::Rejected.new(exchange: delivery.attempts.last))
    end
    delivery
  end

  def arrive(deliveries)
    deliveries.each { |delivery| delivery.update!(status: :delivered, delivered_at: Time.current) }
  end
end
