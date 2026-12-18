# The address where postie confirms a subscription of Amazon SNS. A message names that address in its SubscribeURL, and
# anyone who has the URL of the source can send such a message. So postie does not visit the address of the message. It takes
# the topic and the token, and makes the address that AWS documents:
# https://docs.aws.amazon.com/sns/latest/dg/http-subscription-confirmation-json.html
module Source::SnsSubscription
  # An account has 12 digits. The region becomes a part of the host, so it has no dot.
  TOPIC = /\Aarn:aws(?<china>-cn)?(?:-us-gov)?:sns:(?<region>[a-z]{2}(?:-[a-z]+){1,3}-\d{1,2}):\d{12}:(?<name>[\w-]{1,256})\z/
  LONGEST_TOKEN = 2048

  # The address and the name of the topic, or nil.
  def self.of(topic_arn, token)
    topic = TOPIC.match(topic_arn) if topic_arn.is_a?(String)
    return unless topic && token.is_a?(String) && token.size.between?(1, LONGEST_TOKEN)

    host = Rails.configuration.x.sns.fake_url || "https://sns.#{topic[:region]}.amazonaws.com#{".cn" if topic[:china]}"
    [ "#{host}/?#{{ Action: "ConfirmSubscription", TopicArn: topic_arn, Token: token }.to_query}", topic[:name] ]
  end
end
