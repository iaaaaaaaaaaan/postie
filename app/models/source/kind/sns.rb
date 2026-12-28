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

  # Of a key that is there twice the last one counts, so nothing of the body has to be written anew.
  def opened(body)
    message = message_in(JSON.parse(body, allow_duplicate_key: true))

    if message.payload.is_a?(Enumerable)
      %(#{body.rstrip.delete_suffix("}")},"Message":#{message.reading.body}})
    else
      body
    end
  end

  # The other short texts of an alarm mislead, such as the state that it had before.
  def news_in(body)
    message = message_in(JSON.parse(body, allow_duplicate_key: true))
    alarm = Source::CloudwatchAlarm.in(message.fields)

    if alarm
      JSON.generate(title: alarm.description)
    elsif message.readable?
      message.reading.body
    end
  end

  def sample
    id = SecureRandom.uuid
    topic = "arn:aws:sns:us-west-2:123456789012:alarms"
    alarm = sample_alarm(topic)

    Sample.new(
      name: "A CloudWatch alarm",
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
        Subject: "ALARM: \"checkout-5xx\" in US West (Oregon)",
        Message: JSON.generate(alarm),
        Timestamp: Time.current.utc.iso8601(3)
      }
    )
  end

  private
    def sample_alarm(topic)
      now = Time.current.utc

      {
        AlarmName: "checkout-5xx",
        AlarmDescription: "Customers get errors from the checkout API.",
        AWSAccountId: "123456789012",
        AlarmConfigurationUpdatedTimestamp: now.last_month.iso8601(3),
        NewStateValue: "ALARM",
        NewStateReason: "Threshold Crossed: 1 datapoint [12.0] was greater than the threshold (5.0).",
        StateChangeTime: now.iso8601(3),
        Region: "US West (Oregon)",
        AlarmArn: "arn:aws:cloudwatch:us-west-2:123456789012:alarm:checkout-5xx",
        OldStateValue: "OK",
        OKActions: [],
        AlarmActions: [ topic ],
        InsufficientDataActions: [],
        Trigger: {
          MetricName: "5XXError",
          Namespace: "AWS/ApiGateway",
          StatisticType: "Statistic",
          Statistic: "SUM",
          Unit: nil,
          Dimensions: [ { value: "checkout", name: "ApiName" } ],
          Period: 60,
          EvaluationPeriods: 1,
          DatapointsToAlarm: 1,
          ComparisonOperator: "GreaterThanThreshold",
          Threshold: 5.0,
          TreatMissingData: "notBreaching",
          EvaluateLowSampleCountPercentile: ""
        }
      }
    end

    def delivery_id_header
      "x-amz-sns-message-id"
    end

    def names(webhook)
      [ alarm_in(webhook)&.headline || webhook.fields["Subject"] || topic(webhook) ]
    end

    def topics(webhook)
      [ alarm_in(webhook)&.kind || GENERIC.topic(message_in(webhook.fields)) || type_of(webhook) ]
    end

    def sentence(webhook)
      alarm_in(webhook)&.sentence || subject_and_text(webhook)
    end

    def page(webhook)
      alarm_in(webhook)&.page
    end

    def alarm_in(webhook)
      Source::CloudwatchAlarm.in(message_in(webhook.fields).fields)
    end

    def subject_and_text(webhook)
      text = GENERIC.tells(message_in(webhook.fields))[:what]
      [ first_line(webhook.fields["Subject"]), text ].compact.join(": ")
    end

    # What somebody published, as Amazon SNS sends it: a text, which can be JSON.
    def message_in(fields)
      text = fields["Message"] if fields.is_a?(Hash)
      body = text if text.is_a?(String)
      Webhook.new(headers: { "content-type" => "text/plain" }, body:)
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
