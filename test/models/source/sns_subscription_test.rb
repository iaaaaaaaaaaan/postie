require "test_helper"

class Source::SnsSubscriptionTest < ActiveSupport::TestCase
  TOKEN = "2336412f37fb687f5d51e6e2425c464de12884ce61ea4bb94f2f1e2d"

  {
    "arn:aws:sns:us-west-2:123456789012:deploys" => "sns.us-west-2.amazonaws.com",
    "arn:aws:sns:ap-southeast-3:123456789012:my_Topic-1" => "sns.ap-southeast-3.amazonaws.com",
    "arn:aws-us-gov:sns:us-gov-west-1:123456789012:deploys" => "sns.us-gov-west-1.amazonaws.com",
    "arn:aws-cn:sns:cn-north-1:123456789012:deploys" => "sns.cn-north-1.amazonaws.com.cn"
  }.each do |topic, host|
    test "#{topic} is confirmed at #{host}" do
      url, name = Source::SnsSubscription.of(topic, TOKEN)
      uri = URI(url)

      assert_equal [ "https", host, 443, "/", topic.split(":").last ], [ uri.scheme, uri.host, uri.port, uri.path, name ]
      assert_equal({ "Action" => "ConfirmSubscription", "TopicArn" => topic, "Token" => TOKEN }, Rack::Utils.parse_query(uri.query))
    end
  end

  # sns.s3-us-west-2.amazonaws.com is a host where anyone can put files.
  [
    "arn:aws:sns:s3-us-west-2:123456789012:deploys", "arn:aws:sns:us-west-2.example.com/:123456789012:deploys", "arn:aws:sns:us-west-2@example.com:123456789012:deploys",
    "arn:aws:sns:example:123456789012:deploys", "arn:aws:sns::123456789012:deploys", "arn:aws:sqs:us-west-2:123456789012:deploys", "arn:aws:sns:us-west-2:1:deploys",
    "arn:aws:sns:us-west-2:123456789012:", "arn:aws:sns:us-west-2:123456789012:a\n", "\narn:aws:sns:us-west-2:123456789012:a", "arn:aws:sns:us-west-2:123456789012:a&Action=Publish",
    "https://sns.us-west-2.amazonaws.com/", "", nil, [ "arn:aws:sns:us-west-2:123456789012:deploys" ]
  ].each do |topic|
    test "#{topic.inspect} is no topic" do
      assert_nil Source::SnsSubscription.of(topic, TOKEN)
    end
  end

  test "a token cannot change the address" do
    url, = Source::SnsSubscription.of("arn:aws:sns:us-west-2:123456789012:deploys", "a&Action=Publish#@example.com")

    assert_equal "sns.us-west-2.amazonaws.com", URI(url).host
    assert_equal [ "ConfirmSubscription", "a&Action=Publish#@example.com" ], Rack::Utils.parse_query(URI(url).query).values_at("Action", "Token")
    [ "", nil, 1, "a" * 2049 ].each { |token| assert_nil Source::SnsSubscription.of("arn:aws:sns:us-west-2:123456789012:deploys", token) }
  end
end
