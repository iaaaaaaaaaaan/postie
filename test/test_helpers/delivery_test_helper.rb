module DeliveryTestHelper
  def connect(source, name = "deploys")
    Connection.create!(source:, destination: Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello"))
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
        find_cause(delivery) if delivery.failed?
      end
    end
  end

  # A field that the message of a connection uses, and that some kinds of events stopped having.
  def lose(connection, path, topics: [ "push" ], since: 3.hours.ago, **)
    connection.lost_fields.create!(path:, topics:, since:, **)
  end

  # The cause of a delivery that a test failed, as postie would have found it.
  def find_cause(delivery)
    reason =
      if delivery.last_error == Delivery::GAVE_UP then :outage
      elsif delivery.last_error || delivery.attempts.none? then :message
      else delivery.destination.fault_in(delivery.attempts.last)
      end

    delivery.tap { it.update_columns(cause_id: Cause.behind(reason, reason == :message ? it.connection : it.destination, since: it.updated_at).id) }
  end
end
