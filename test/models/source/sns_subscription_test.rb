require "test_helper"

class Source::SnsSubscriptionTest < ActiveSupport::TestCase
  TOPIC = "arn:aws:sns:us-west-2:123456789012:deploys"
  TOKEN = "2336412f37fb687f5d51e6e2425c464de12884ce61ea4bb94f2f1e2d"

  {
    "arn:aws:sns:us-west-2:123456789012:deploys" => "sns.us-west-2.amazonaws.com",
    "arn:aws:sns:ap-southeast-3:123456789012:my_Topic-1" => "sns.ap-southeast-3.amazonaws.com",
    "arn:aws-us-gov:sns:us-gov-west-1:123456789012:deploys" => "sns.us-gov-west-1.amazonaws.com",
    "arn:aws-cn:sns:cn-north-1:123456789012:deploys" => "sns.cn-north-1.amazonaws.com.cn"
  }.each do |topic_arn, host|
    test "#{topic_arn} is confirmed at #{host}" do
      subscription = Source::SnsSubscription.new(topic_arn, TOKEN)

      assert_predicate subscription, :valid?
      assert_equal topic_arn.split(":").last, subscription.topic
      assert_operator subscription.confirm_url, :start_with?, "https://#{host}/?"
      assert_equal(
        { "Action" => "ConfirmSubscription", "TopicArn" => topic_arn, "Token" => TOKEN },
        query_of(subscription)
      )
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
    "arn:aws:sns:us-west-2:123456789012:a\n",
    "\narn:aws:sns:us-west-2:123456789012:a",
    "arn:aws:sns:us-west-2:123456789012:a&Action=Publish",
    "https://sns.us-west-2.amazonaws.com/",
    "",
    nil,
    [ "arn:aws:sns:us-west-2:123456789012:deploys" ]
  ].each do |topic_arn|
    test "#{topic_arn.inspect} is no topic" do
      assert_not_predicate Source::SnsSubscription.new(topic_arn, TOKEN), :valid?
    end
  end

  [ "", nil, 1, "a" * 2049 ].each do |token|
    test "#{token.inspect.truncate(20)} is no token" do
      assert_not_predicate Source::SnsSubscription.new(TOPIC, token), :valid?
    end
  end

  test "a token cannot change the address" do
    subscription = Source::SnsSubscription.new(TOPIC, "a&Action=Publish#@example.com")

    assert_operator subscription.confirm_url, :start_with?, "https://sns.us-west-2.amazonaws.com/?"
    assert_equal(
      { "Action" => "ConfirmSubscription", "TopicArn" => TOPIC, "Token" => "a&Action=Publish#@example.com" },
      query_of(subscription)
    )
  end

  private
    def query_of(subscription)
      Rack::Utils.parse_query URI(subscription.confirm_url).query
    end
end
