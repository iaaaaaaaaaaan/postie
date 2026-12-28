require "test_helper"

class Source::SnsTopicTest < ActiveSupport::TestCase
  TOPIC = "arn:aws:sns:us-west-2:123456789012:deploys"

  {
    TOPIC => "sns.us-west-2.amazonaws.com",
    "arn:aws:sns:ap-southeast-3:123456789012:my_Topic-1" => "sns.ap-southeast-3.amazonaws.com",
    "arn:aws-us-gov:sns:us-gov-west-1:123456789012:deploys" => "sns.us-gov-west-1.amazonaws.com",
    "arn:aws-cn:sns:cn-north-1:123456789012:deploys" => "sns.cn-north-1.amazonaws.com.cn"
  }.each do |arn, host|
    test "a subscription to #{arn} is confirmed at #{host}" do
      topic = Source::SnsTopic.new(arn)

      assert_predicate topic, :valid?
      assert_equal arn.split(":").last, topic.name
      assert_confirms_at host, arn, "2336412f", topic
    end
  end

  [
    "arn:aws:sns:s3-us-west-2:123456789012:deploys", # sns.s3-us-west-2.amazonaws.com has files of anyone.
    "arn:aws:sns:us-west-2.example.com/:123456789012:deploys",
    "arn:aws:sns:us-west-2@example.com:123456789012:deploys",
    "arn:aws:sns:example:123456789012:deploys",
    "arn:aws:sns::123456789012:deploys",
    "arn:aws:sqs:us-west-2:123456789012:deploys",
    "arn:aws:sns:us-west-2:1:deploys",
    "arn:aws:sns:us-west-2:123456789012:",
    "#{TOPIC}\n",
    "\n#{TOPIC}",
    "#{TOPIC}&Action=Publish",
    "https://sns.us-west-2.amazonaws.com/",
    "",
    nil,
    [ TOPIC ]
  ].each do |arn|
    test "#{arn.inspect} is no topic" do
      assert_not_predicate Source::SnsTopic.new(arn), :valid?
    end
  end

  test "a token cannot change the address" do
    assert_confirms_at "sns.us-west-2.amazonaws.com", TOPIC, "a&Action=Publish\#@example.com", Source::SnsTopic.new(TOPIC)
  end

  private
    def assert_confirms_at(host, arn, token, topic)
      url = URI(topic.confirm_url(token))

      assert_equal [ "https", host, 443, "/" ], [ url.scheme, url.host, url.port, url.path ]
      assert_equal(
        { "Action" => "ConfirmSubscription", "TopicArn" => arn, "Token" => token },
        Rack::Utils.parse_query(url.query)
      )
    end
end
