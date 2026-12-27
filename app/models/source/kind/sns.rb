# https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html
class Source::Kind::Sns < Source::Kind
  def title
    "Amazon SNS"
  end

  def setup
    "In Amazon SNS, add a subscription to the topic, with the protocol HTTPS and this URL as the endpoint."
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
    subscription = Source::SnsSubscription.new(webhook.fields["TopicArn"], webhook.fields["Token"])

    if unsubscribes?(webhook)
      { status: 200, passed: true, note: end_of(subscription) }
    elsif subscription.valid?
      {
        status: 200,
        passed: true,
        note: "It asked postie to confirm a subscription to #{subscription.topic} at AWS.",
        confirm_url: subscription.confirm_url
      }
    else
      {
        status: 400,
        passed: false,
        note: "The confirmation names no topic of Amazon SNS with a token, so postie did not visit AWS."
      }
    end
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
    def id_header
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

    # CloudWatch sends an alarm as JSON in the Message. With raw delivery, the message is all that comes.
    def message_in(webhook)
      message = webhook.fields["Message"]

      if message.is_a?(String)
        Webhook.new(headers: { "content-type" => "text/plain" }, body: message)
      else
        webhook
      end
    end

    def type_of(webhook)
      webhook.headers["x-amz-sns-message-type"]
    end

    def subscribes?(webhook)
      type_of(webhook) == "SubscriptionConfirmation"
    end

    # Its token would start the subscription again, so postie must not visit AWS with it.
    def unsubscribes?(webhook)
      type_of(webhook) == "UnsubscribeConfirmation"
    end

    def end_of(subscription)
      if subscription.valid?
        "It says that the subscription to #{subscription.topic} ended, so nothing more comes from it."
      else
        "It says that the subscription ended, so nothing more comes from it."
      end
    end
end
