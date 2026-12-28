require "test_helper"
require "test_helpers/sns_test_helper"

class Source::SnsSignatureTest < ActiveSupport::TestCase
  include SnsTestHelper

  MISMATCH = "The signature did not match."
  NOT_AS_SENT = "This is not a message as Amazon SNS sends it."
  FOREIGN_ADDRESS = "The SigningCertURL is not an address of Amazon SNS in the region of the topic."

  # Amazon SNS signed these. They are test messages of the AWS SDK for Java, under the Apache License 2.0:
  # https://github.com/aws/aws-sdk-java-v2/tree/master/services-custom/sns-message-manager/src/test/resources
  test "each kind of message that Amazon SNS signed passes" do
    signed = JSON.parse(file_fixture("signed_by_amazon_sns.json").read)
    aws.pages.merge! signed["certificates"]

    travel_to Time.utc(2026, 3, 6, 20, 5) do
      refusals = signed["messages"].to_h do |message|
        webhook = Webhook.new(headers: aws.headers(message["Type"]), body: message.to_json)
        [ message.values_at("Type", "SignatureVersion", "Subject"), refusal_of(webhook) ]
      end

      assert_equal(
        {
          [ "Notification", "1", "My message subject" ] => nil,
          [ "Notification", "2", nil ] => nil,
          [ "SubscriptionConfirmation", "1", nil ] => nil,
          [ "UnsubscribeConfirmation", "2", nil ] => nil
        },
        refusals
      )
    end
  end

  {
    "Notification" => %w[ Message MessageId Timestamp ],
    "SubscriptionConfirmation" => %w[ Message MessageId SubscribeURL Timestamp Token ],
    "UnsubscribeConfirmation" => %w[ Message MessageId SubscribeURL Timestamp Token ]
  }.to_a.product(%w[ 1 2 ]).each do |(type, signed_fields), version|
    test "a #{type} with signature version #{version} passes, until somebody changes a signed field" do
      message = sns_webhook(type, SignatureVersion: version)

      assert_nil refusal_of(message)
      signed_fields.each { |field| assert_refused MISMATCH, changed(message, field => "another") }
    end
  end

  test "a subject is signed when there is one" do
    with_subject = notification(Subject: "Backup finished")

    assert_nil refusal_of(with_subject)
    assert_refused MISMATCH, changed(with_subject, "Subject" => nil)
    assert_refused MISMATCH, changed(notification, "Subject" => "Backup finished")
  end

  test "a signature counts for its topic only" do
    another_topic = FakeAws::TOPIC.sub("123456789012", "210987654321")

    assert_refused MISMATCH, changed(notification, "TopicArn" => another_topic)
  end

  test "a text that somebody published cannot pass for the fields that Amazon SNS writes after it" do
    published = notification(Message: "Hello\nMessageId\n1\nTimestamp\n2026\nTopicArn\n#{FakeAws::TOPIC}")
    rest = published.fields.slice("MessageId", "Timestamp", "TopicArn").flat_map(&:itself).join("\n")
    forged = changed(
      published,
      "Message" => "Hello",
      "MessageId" => "1",
      "Timestamp" => "2026",
      "TopicArn" => "#{FakeAws::TOPIC}\n#{rest}"
    )

    assert_nil refusal_of(published)
    assert_refused NOT_AS_SENT, forged
  end

  test "a message whose headers name another type is refused" do
    message = notification

    assert_refused NOT_AS_SENT, message.with_headers("x-amz-sns-message-type" => "SubscriptionConfirmation")
    assert_refused NOT_AS_SENT, Webhook.new(body: message.body)
  end

  test "a body that is no message is refused" do
    assert_refused NOT_AS_SENT, Webhook.new(headers: aws.headers("Notification"), body: "[]")
  end

  {
    "MessageId" => nil,
    "Message" => { "id" => 1 },
    "Signature" => "no base64!",
    "Type" => "Another"
  }.each do |field, value|
    test "a message with #{value.inspect} as its #{field} is refused" do
      assert_refused NOT_AS_SENT, changed(notification, field => value)
    end
  end

  test "a signature of any other length is refused" do
    [ "", "a", "a" * 257 ].each do |bytes|
      signature = [ bytes ].pack("m0")

      assert_equal 401, refusal_of(changed(notification, "Signature" => signature)).status
    end
  end

  test "a raw message is refused, with a word how to turn that off" do
    headers = aws.headers("Notification").merge("x-amz-sns-rawdelivery" => "true")

    refusal = refusal_of(Webhook.new(headers:, body: "Hello world!"))

    assert_equal 401, refusal.status
    assert_match "edit the subscription and turn off raw message delivery", refusal.reason
  end

  test "a signature version that postie does not know is refused" do
    assert_refused "postie checks a SignatureVersion of 1 or 2, and this message has another one.",
      notification(SignatureVersion: "3")
  end

  [
    "https://example.com/#{FakeAws::CERTIFICATE}",
    "https://sns.us-west-2.amazonaws.com.example.com/#{FakeAws::CERTIFICATE}",
    "https://example.com/#{FakeAws::CERTIFICATE_URL}",
    "https://sns.us-west-2.amazonaws.com@example.com/#{FakeAws::CERTIFICATE}",
    "https://sns.us-west-2.amazonaws.com\\@example.com/#{FakeAws::CERTIFICATE}",
    "https://example.com@sns.us-west-2.amazonaws.com/#{FakeAws::CERTIFICATE}",
    "https://a.sns.us-west-2.amazonaws.com/#{FakeAws::CERTIFICATE}",
    "https://snsxus-west-2xamazonaws.com/#{FakeAws::CERTIFICATE}", # a name that anyone can register
    "https://sns.s3-us-west-2.amazonaws.com/#{FakeAws::CERTIFICATE}", # has files of anyone
    "https://sns.us-east-1.amazonaws.com/#{FakeAws::CERTIFICATE}",
    "https://sns.cn-north-1.amazonaws.com.cn/#{FakeAws::CERTIFICATE}",
    "https://sns.us-west-2.amazonaws.com:8443/#{FakeAws::CERTIFICATE}",
    "http://sns.us-west-2.amazonaws.com/#{FakeAws::CERTIFICATE}",
    "https://sns.us-west-2.amazonaws.com/?Action=GetTopicAttributes&a=/a.pem", # answers with a text of anyone
    "#{FakeAws::CERTIFICATE_URL}?Action=GetTopicAttributes",
    "#{FakeAws::CERTIFICATE_URL}#a",
    "#{FakeAws::CERTIFICATE_URL}\n",
    "\n#{FakeAws::CERTIFICATE_URL}",
    "",
    nil,
    [ FakeAws::CERTIFICATE_URL ]
  ].each do |url|
    test "postie asks for no certificate at #{url.inspect}" do
      assert_refused FOREIGN_ADDRESS, notification(SigningCertURL: url)
      assert_empty asked_of_aws
    end
  end

  test "a message is refused when it brings a certificate of its own, from a host of its own" do
    forger = FakeCertificates.certify("sns.amazonaws.com", OpenSSL::PKey::RSA.new(2048))
    url = "https://example.com/#{FakeAws::CERTIFICATE}"
    aws.pages[url] = forger.certificate.to_pem

    assert_refused FOREIGN_ADDRESS, notification(by: forger, SigningCertURL: url)
    assert_refused MISMATCH, notification(by: forger)
  end

  {
    "arn:aws-cn:sns:cn-north-1:123456789012:deploys" => "sns.cn-north-1.amazonaws.com.cn",
    "arn:aws-us-gov:sns:us-gov-east-1:123456789012:deploys" => "sns.us-gov-east-1.amazonaws.com"
  }.each do |topic, host|
    test "a message of #{topic} passes with the certificate at #{host}" do
      url = "https://#{host}/#{FakeAws::CERTIFICATE}"
      aws.pages[url] = FakeCertificates.signer.certificate.to_pem

      assert_nil refusal_of(notification(TopicArn: topic, SigningCertURL: url))
    end
  end

  test "a message without a topic of Amazon SNS is refused" do
    assert_refused "The TopicArn names no topic of Amazon SNS.",
      notification(TopicArn: "arn:aws:sqs:us-west-2:123456789012:deploys")
  end

  private
    def refusal_of(webhook)
      Source::SnsSignature.new(webhook).refusal
    end

    def assert_refused(reason, webhook)
      assert_equal Webhook::Refusal.new(401, reason), refusal_of(webhook)
    end

    def changed(webhook, fields)
      Webhook.new(headers: webhook.headers, body: webhook.fields.merge(fields).compact.to_json)
    end
end
