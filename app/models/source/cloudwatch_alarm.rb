# https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Notify_Users_Alarm_Changes.html#alarm-sns-schema
# An alarm of a metric, a composite alarm and an alarm of logs have these fields in common.
class Source::CloudwatchAlarm
  FIELDS = %w[ AlarmName NewStateValue NewStateReason StateChangeTime Region AlarmArn ]
  ARN = /\Aarn:(?<partition>aws[a-z-]*):cloudwatch:(?<region>#{Source::SnsTopic::REGION}):/
  CONSOLES = {
    "aws" => "console.aws.amazon.com",
    "aws-cn" => "console.amazonaws.cn",
    "aws-us-gov" => "console.amazonaws-us-gov.com"
  }

  def self.in(fields)
    new(fields) if fields.values_at(*FIELDS).all?(String)
  end

  def initialize(fields)
    @fields = fields
  end

  def kind
    "CloudWatch · #{@fields["NewStateValue"]}"
  end

  # As in "ALARM: checkout-5xx in US East (N. Virginia)"
  def headline
    "#{@fields["NewStateValue"]}: #{@fields["AlarmName"]} in #{@fields["Region"]}"
  end

  def sentence
    "#{headline}: #{@fields["NewStateReason"]}"
  end

  def description
    @fields["AlarmDescription"].to_s
  end

  # As CloudWatch writes it in its mails about an alarm.
  def page
    arn = ARN.match(@fields["AlarmArn"])
    console = CONSOLES[arn[:partition]] if arn

    if console
      region = arn[:region]
      name = ERB::Util.url_encode(@fields["AlarmName"])
      "https://#{region}.#{console}/cloudwatch/deeplink.js?region=#{region}#alarmsV2:alarm/#{name}"
    end
  end
end
