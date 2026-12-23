# Yesterday, three events of Stripe went to Slack, with the message that postie makes by itself.
require "active_support/testing/time_helpers"

include ActiveSupport::Testing::TimeHelpers
travel_to 1.day.ago.noon

stripe = Source.create!(name: "Stripe", kind: "stripe", token: "stripe")
billing = Destination::Slack.create!(name: "billing", webhook_url: "#{ENV.fetch("SLACK_URL")}/services/billing")

# They come before the connection, so that no job sends them now.
headers = { "content-type" => "application/json; charset=utf-8", "user-agent" => "Stripe/1.0 (+https://stripe.com/docs/webhooks)" }
events = [
  { id: "evt_1", object: "event", type: "invoice.paid", data: { object: { customer_email: "ada@example.com" } } },
  { id: "evt_2", object: "event", type: "invoice.payment_failed", data: { object: { customer_email: "ben@example.com" } } },
  { id: "evt_3", object: "event", type: "customer.created", data: { object: { email: "cleo@example.com" } } }
].map do |body|
  travel 10.minutes
  stripe.receive(Webhook.new(headers:, body: body.to_json)).tap(&:answered)
end

connection = Connection.create!(source: stripe, destination: billing, transform: Transform.starter("slack", "stripe"), created_at: stripe.created_at)
events.each do |event|
  came = event.created_at
  delivery = event.deliveries.create!(connection:, status: :delivered, created_at: came, delivered_at: came + 1.second)
  message = { text: "Stripe #{event.name} · #{event.sender_id}" }
  delivery.attempts.create!(sent_at: came, duration: 84, request_body: message.to_json, response_code: 200, response_body: "ok")
end
