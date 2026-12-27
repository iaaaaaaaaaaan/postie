# Anyone who has the URL of a source can send a confirmation with any address as its SubscribeURL. So postie never visits
# that one, and makes the address that AWS documents:
# https://docs.aws.amazon.com/sns/latest/dg/http-subscription-confirmation-json.html
class Source::SnsSubscription
  # The region becomes a part of the host, so it has no dot.
  TOPIC_ARN = /
    \Aarn:aws(?<china>-cn)?(?:-us-gov)?:sns:
    (?<region>[a-z]{2}(?:-[a-z]+){1,3}-\d{1,2}):
    (?<account>\d{12}):
    (?<topic>[\w-]{1,256})\z
  /x
  LONGEST_TOKEN = 2048

  def initialize(topic_arn, token)
    @topic_arn, @token = topic_arn, token
    @parts = TOPIC_ARN.match(topic_arn) if topic_arn.is_a?(String)
  end

  def valid?
    @parts.present? && @token.is_a?(String) && @token.size.between?(1, LONGEST_TOKEN)
  end

  def topic
    @parts[:topic]
  end

  def confirm_url
    "https://#{host}/?#{query}"
  end

  private
    def host
      if @parts[:china]
        "sns.#{@parts[:region]}.amazonaws.com.cn"
      else
        "sns.#{@parts[:region]}.amazonaws.com"
      end
    end

    def query
      { Action: "ConfirmSubscription", TopicArn: @topic_arn, Token: @token }.to_query
    end
end
