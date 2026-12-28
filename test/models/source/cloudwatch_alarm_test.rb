require "test_helper"

class Source::CloudwatchAlarmTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  # Their fields are those of the schemas that AWS documents, and their texts are those of its examples:
  # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Notify_Users_Alarm_Changes.html
  # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/cloudwatch-and-eventbridge.html
  setup { @alarms = JSON.parse(file_fixture("cloudwatch_alarms.json").read) }

  test "the first message about an alarm says what, how bad, where, why and since when, and leads to it" do
    messages = @alarms.transform_values { |alarm| first_message_about(event_of(alarm)).lines(chomp: true) }

    console = "https://us-east-1.console.aws.amazon.com/cloudwatch/deeplink.js?region=us-east-1#alarmsV2:alarm"
    assert_equal(
      {
        "metric" => [
          "ALARM: <#{console}/ServerCpuTooHigh|ServerCpuTooHigh> in US East (N. Virginia)",
          @alarms["metric"]["NewStateReason"].sub(">", "&gt;"),
          "Since <!date^1570035880^{date_short_pretty} at {time}|2019-10-02 17:04 UTC> · Alarms"
        ],
        "composite" => [
          "OK: <#{console}/ServiceAggregatedAlarm|ServiceAggregatedAlarm> in US East (N. Virginia)",
          @alarms["composite"]["NewStateReason"],
          "Since <!date^1658505465^{date_short_pretty} at {time}|2022-07-22 15:57 UTC> · Alarms"
        ],
        "logs" => [
          "ALARM: <#{console}/HighErrorRate|HighErrorRate> in US East (N. Virginia)",
          @alarms["logs"]["NewStateReason"].sub(">", "&gt;"),
          "Since <!date^1781093730^{date_short_pretty} at {time}|2026-06-10 12:15 UTC> · Alarms"
        ]
      },
      messages
    )
  end

  test "the first message is the same before the first alarm, and leaves other messages of the topic a sentence" do
    source = Source.create!(name: "Alarms", kind: "sns")
    before = flow_for(source)
    text = event_with("Backup finished", "42 GB in 11 minutes")

    assert_equal before, flow_for(text.source)
    assert_equal "<#{text.url}|Backup finished: 42 GB in 11 minutes> · Alarms", sent_by(before, text)
    assert_match(/^Threshold Crossed: /, sent_by(before, event_of(@alarms["metric"])))
  end

  test "a connection of before still says why, in one sentence" do
    event = event_of(@alarms["metric"])

    sentence = sent_by(sending({ path: "event.what" }), event)

    assert_equal(
      "ALARM: ServerCpuTooHigh in US East (N. Virginia): #{@alarms["metric"]["NewStateReason"].sub(">", "&gt;")}",
      sentence
    )
    assert_equal "ALARM: ServerCpuTooHigh in US East (N. Virginia)", event.name
  end

  %w[ AlarmName NewStateValue NewStateReason StateChangeTime Region AlarmArn ].each do |field|
    test "what only looks like an alarm, without its #{field}, gets no message with a hole in it" do
      event = event_of(@alarms["metric"].except(field))

      assert_equal "Notification", event.topic
      assert_no_match(/Since/, first_message_about(event))
    end
  end

  test "an alarm has a kind of its own for each state" do
    %w[ ALARM OK INSUFFICIENT_DATA ].each do |state|
      alarm = @alarms["metric"].merge("NewStateValue" => state)

      assert_equal "CloudWatch · #{state}", event_of(alarm).topic
    end
  end

  test "the wire tells an alarm by its description, and not by the state that it had before" do
    details = @alarms.values.map { |alarm| Event.described.find(event_of(alarm).id).summary.detail }

    assert_equal [ "The server has little room left.", nil, "Alarm when error count exceeds threshold" ], details
  end

  test "an alarm is at the console of its part of AWS, whatever characters its name has" do
    {
      "arn:aws:cloudwatch:eu-west-1:123456789012:alarm:a" => "https://eu-west-1.console.aws.amazon.com/",
      "arn:aws-cn:cloudwatch:cn-north-1:123456789012:alarm:a" => "https://cn-north-1.console.amazonaws.cn/",
      "arn:aws-us-gov:cloudwatch:us-gov-west-1:123456789012:alarm:a" =>
        "https://us-gov-west-1.console.amazonaws-us-gov.com/"
    }.each do |arn, console|
      link = event_of(@alarms["metric"].merge("AlarmArn" => arn, "AlarmName" => "Orders/EU: 5 % late>")).link

      assert_operator link, :start_with?, console
      assert_operator link, :end_with?, "#alarmsV2:alarm/Orders%2FEU%3A%205%20%25%20late%3E"
    end
  end

  test "an alarm without a place that postie knows leads to no other site" do
    [
      "",
      "arn:aws:cloudwatch:example.com/:123456789012:alarm:a",
      "arn:aws-iso:cloudwatch:us-iso-east-1:123456789012:alarm:a"
    ].each do |arn|
      assert_nil event_of(@alarms["metric"].merge("AlarmArn" => arn)).link, arn
    end
  end

  private
    def event_of(alarm)
      event_with "ALARM: ...", alarm.to_json
    end

    def event_with(subject, message)
      source = Source.find_or_create_by!(name: "Alarms", kind: "sns")
      body = { Type: "Notification", Subject: subject, Message: message }.to_json

      source.receive Webhook.new(headers: { "x-amz-sns-message-type" => "Notification" }, body:, sample: true)
    end

    def flow_for(source)
      draft = Draft.of_new_connection(users(:one), source:, destination: destinations(:deploys))
      draft.flow.to_transform
    end

    def first_message_about(event)
      sent_by flow_for(event.source), event
    end

    def sent_by(flow, event)
      Transform.run_event(flow, event, "slack").payload["text"]
    end
end
