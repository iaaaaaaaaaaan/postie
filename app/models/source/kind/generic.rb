class Source::Kind::Generic < Source::Kind
  # As in x-event-key, x-shop-topic, and ce-type of CloudEvents.
  EVENT_HEADER = /(?:\A|-)(?:event|topic)(?:-(?:key|type|name))?\z|\Ace-type\z/
  EVENT_FIELDS = %w[ type event event_type eventType event_name webhookEvent object_kind kind topic ]

  FIELDS_FOR_A_CHAT = [ /\Atitle\z/i, /\Asubject\z/i, /\Amessage\z/i, /\Atext\z/i, /name\z/i ]
  MOST_FIELDS = 1_000

  def title
    "Generic webhook"
  end

  def signature
    StandardWebhooks
  end

  def signature_title
    "Standard Webhooks"
  end

  def secret_hint
    "Give it to the sender. It signs webhook-id, webhook-timestamp and the body of each webhook, " \
      "and sends the signature as webhook-signature."
  end

  def guide
    "https://www.standardwebhooks.com"
  end

  def sends?(webhook)
    true
  end

  def sample
    now = Time.current.utc

    Sample.new(
      name: "A paid order",
      headers: { "webhook-id" => StandardWebhooks.new_id, "webhook-timestamp" => now.to_i.to_s },
      payload: {
        type: "order.paid",
        timestamp: now.iso8601(3),
        data: { id: "ord_1042", name: "Order 1042", total: "48.00", currency: "EUR" }
      }
    )
  end

  private
    def delivery_id_header
      "webhook-id"
    end

    def topics(webhook)
      [ event_in_headers(webhook) || event_in_fields(webhook), webhook.fields["action"] ]
    end

    def event_in_headers(webhook)
      _, event = webhook.headers.find { |name, _| name.match?(EVENT_HEADER) }
      event
    end

    def event_in_fields(webhook)
      webhook.fields.values_at(*EVENT_FIELDS).find { |value| value.is_a?(String) }
    end

    def sentence(webhook)
      [ topic(webhook), told_by(webhook) ].compact.uniq(&:downcase).join(": ")
    end

    def told_by(webhook)
      payload = webhook.reading.payload if webhook.reading.is_a?(Webhook::Reading)

      if payload.is_a?(Hash)
        first_line text_for_a_chat(payload)
      else
        first_line payload
      end
    end

    # https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md#payload-structure
    def text_for_a_chat(payload)
      texts = [ payload["data"], payload ].grep(Hash).flat_map { |fields| texts_in(fields) }

      FIELDS_FOR_A_CHAT.each do |field|
        _, text = texts.find { |name, _| name.match?(field) }
        return text if text
      end

      nil
    end

    def texts_in(fields)
      fields.first(MOST_FIELDS).select { |_, value| first_line(value) }
    end
end
