# https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html
class Source::Kind::Sns < Source::Kind
  def title
    "Amazon SNS"
  end

  def setup
    "In Amazon SNS, add a subscription to the topic, with the protocol HTTPS and this URL as the endpoint. " \
      "Leave raw message delivery off, because a raw message has no signature."
  end

  def signs_with_certificate?
    true
  end

  def url_check_hint
    "Amazon SNS sends a confirmation to this URL, and nothing else until postie has confirmed the subscription " \
      "at AWS. postie does that by itself."
  end

  def sends?(webhook)
    webhook.headers.key?("x-amz-sns-message-type")
  end

  def checks_url?(webhook)
    webhook.request_method == "POST" && (subscribes?(webhook) || unsubscribes?(webhook))
  end

  def answer_to_url_check(webhook)
    topic = Source::SnsTopic.new(webhook.fields["TopicArn"])

    if unsubscribes?(webhook)
      # Its token would start the subscription again.
      {
        status: 200,
        passed: true,
        note: "It says that the subscription to #{topic.name} ended, so nothing more comes from it."
      }
    else
      {
        status: 200,
        passed: true,
        note: "It asked postie to confirm a subscription to #{topic.name} of the AWS account #{topic.account}.",
        confirm_url: topic.confirm_url(webhook.fields["Token"])
      }
    end
  end

  # The signature covers this id, and not the one in the headers.
  def sender_id(webhook)
    one_line(webhook.fields["MessageId"]) || super
  end

  def sample
    id = SecureRandom.uuid
    topic = "arn:aws:sns:us-west-2:123456789012:deploys"

    Sample.new(
      name: "An Amazon SNS message",
      headers: {
        "content-type" => "text/plain; charset=UTF-8",
        "x-amz-sns-message-type" => "Notification",
        "x-amz-sns-message-id" => id,
        "x-amz-sns-topic-arn" => topic
      },
      payload: {
        Type: "Notification",
        MessageId: id,
        TopicArn: topic,
        Subject: "Deploy finished",
        Message: "api 1.2.0 is live in us-west-2.",
        Timestamp: Time.current.utc.iso8601(3)
      }
    )
  end

  private
    def delivery_id_header
      "x-amz-sns-message-id"
    end

    def names(webhook)
      [ webhook.fields["Subject"] || type_of(webhook) ]
    end

    def topics(webhook)
      [ type_of(webhook) ]
    end

    def sentence(webhook)
      message = message_in(webhook)
      headline = webhook.fields["Subject"] || message.fields["AlarmName"]
      reason = message.fields["NewStateReason"] || GENERIC.tells(message)[:what]

      [ first_line(headline), first_line(reason) ].compact.join(": ")
    end

    def message_in(webhook)
      if raw_delivery?(webhook)
        webhook
      else
        Webhook.new(headers: { "content-type" => "text/plain" }, body: webhook.fields["Message"])
      end
    end

    def raw_delivery?(webhook)
      !webhook.fields["Message"].is_a?(String)
    end

    def type_of(webhook)
      webhook.headers["x-amz-sns-message-type"]
    end

    def subscribes?(webhook)
      type_of(webhook) == "SubscriptionConfirmation"
    end

    def unsubscribes?(webhook)
      type_of(webhook) == "UnsubscribeConfirmation"
    end
end
