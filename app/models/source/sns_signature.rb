# https://docs.aws.amazon.com/sns/latest/dg/sns-verify-signature-of-message-verify-message-signature.html
class Source::SnsSignature
  IN_NOTIFICATION = %w[ Message MessageId Subject Timestamp TopicArn Type ]
  IN_CONFIRMATION = %w[ Message MessageId SubscribeURL Timestamp Token TopicArn Type ]
  SIGNED_FIELDS = {
    "Notification" => IN_NOTIFICATION,
    "SubscriptionConfirmation" => IN_CONFIRMATION,
    "UnsubscribeConfirmation" => IN_CONFIRMATION
  }
  OPTIONAL_FIELD = "Subject"
  FIELD_OF_LINES = "Message"
  DIGESTS = { "1" => "SHA1", "2" => "SHA256" }

  RAW = "A raw message has no signature. In Amazon SNS, edit the subscription and turn off raw message delivery."

  def initialize(webhook)
    @webhook = webhook
    @fields = webhook.fields
    @topic = Source::SnsTopic.new(@fields["TopicArn"])
  end

  def refusal
    fault = fault_in_message || fault_in_signature
    Webhook::Refusal.new(401, fault) if fault
  rescue Source::SnsCertificate::Unavailable => error
    # Amazon SNS sends a message again after a 5XX, and never after another refusal.
    Webhook::Refusal.new(503, error.message)
  end

  private
    def fault_in_message
      if raw?
        RAW
      elsif !as_amazon_sns_sends_it?
        "This is not a message as Amazon SNS sends it."
      elsif !@topic.valid?
        "The TopicArn names no topic of Amazon SNS."
      elsif !DIGESTS.key?(@fields["SignatureVersion"])
        "postie checks a SignatureVersion of 1 or 2, and this message has another one."
      elsif !certificate_url_of_topic?
        "The SigningCertURL is not an address of Amazon SNS in the region of the topic."
      end
    end

    def raw?
      @webhook.headers["x-amz-sns-rawdelivery"] == "true"
    end

    def as_amazon_sns_sends_it?
      type = @fields["Type"]
      signed = SIGNED_FIELDS[type]
      type == @webhook.headers["x-amz-sns-message-type"] && signed&.all? { |name| usable?(name) } && signature.present?
    end

    # A line break in another field could pass for the start of the next one.
    def usable?(name)
      value = @fields[name]

      if value.is_a?(String)
        name == FIELD_OF_LINES || !value.match?(/[\r\n]/)
      else
        name == OPTIONAL_FIELD && value.nil?
      end
    end

    def signature
      @fields["Signature"].unpack1("m0") if @fields["Signature"].is_a?(String)
    rescue ArgumentError
      nil
    end

    def certificate_url_of_topic?
      url = @fields["SigningCertURL"]
      url.is_a?(String) && url.match?(%r{\Ahttps://#{Regexp.escape(@topic.host)}/[\w-]+\.pem\z})
    end

    def fault_in_signature
      certificate = Source::SnsCertificate.at(@fields["SigningCertURL"])

      if !certificate.valid_at?(@webhook.received_at)
        "The certificate of the signature was not valid when the message came."
      elsif !signed_with?(certificate)
        Source::Intake::MISMATCH
      end
    end

    def signed_with?(certificate)
      certificate.signed?(signed_text, signature, DIGESTS[@fields["SignatureVersion"]])
    end

    def signed_text
      signed = @fields.slice(*SIGNED_FIELDS[@fields["Type"]]).compact
      signed.sort.map { |name, value| "#{name}\n#{value}\n" }.join
    end
end
