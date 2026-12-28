class Source::SnsTopic
  REGION = /[a-z]{2}(?:-[a-z]+){1,3}-\d{1,2}/
  ARN = /
    \Aarn:aws(?<china>-cn)?(?:-us-gov)?:sns:
    (?<region>#{REGION}):
    (?<account>\d{12}):
    (?<name>[\w-]{1,256})\z
  /x

  def initialize(arn)
    @arn = arn
    @parts = ARN.match(arn) if arn.is_a?(String)
  end

  def valid?
    @parts.present?
  end

  def name
    @parts[:name]
  end

  def account
    @parts[:account]
  end

  def host
    if @parts[:china]
      "sns.#{@parts[:region]}.amazonaws.com.cn"
    else
      "sns.#{@parts[:region]}.amazonaws.com"
    end
  end

  # https://docs.aws.amazon.com/sns/latest/api/API_ConfirmSubscription.html
  def confirm_url(token)
    query = { Action: "ConfirmSubscription", TopicArn: @arn, Token: token }.to_query
    "https://#{host}/?#{query}"
  end
end
