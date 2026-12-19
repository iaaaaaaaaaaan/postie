# One event as Shape::Judge reads it.
class Shape::Seen < Data.define(:event, :envelope, :topic, :fields)
  def self.of(event)
    envelope = event.envelope
    fields = Shape::Fields.of(envelope) or return
    webhook = Webhook.new(headers: event.headers, body: event.body)

    new(event:, envelope:, fields:, topic: Source::Kind.of(webhook).topic(webhook).to_s)
  end
end
