# A queue of Amazon SQS, which a consumer of the team reads.
# https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_SendMessage.html
#
# A retry after a lost answer can put a message there twice. A FIFO queue drops the repeat of a deduplication ID, but
# only for five minutes, and a standard queue drops none. So each message has the ID of its delivery, for the consumer.
class Destination::Sqs < Destination
  include OverAws

  QUEUE_URL = %r{https://sqs\.[a-z0-9-]+\.amazonaws\.com(?:\.cn)?/\d{12}/(?=[\w.-]{1,80}\z)[\w-]+(?:\.fifo)?}
  SIZE = 1.megabyte # of the body and the attributes together
  UNHELD = /[^\t\n\r\u{20}-\u{D7FF}\u{E000}-\u{FFFD}\u{10000}-\u{10FFFF}]/
  GROUP = /\A[!-~]{1,128}\z/

  setup :queue_url, as: :url, label: "Queue URL", placeholder: "https://sqs.us-east-1.amazonaws.com/123456789012/orders.fifo",
    hint: "After a lost answer postie sends again, so a message can arrive twice.",
    more: [ "How to skip the second one", "Its attribute postie-delivery stays the same, so your consumer can skip the repeat. A FIFO queue skips one that comes within five minutes." ]
  takes_access_key(/\AA[A-Z0-9]{19}\z/, rule: "must start with AKIA and have 20 characters",
    hint: "Of a user that may do sqs:SendMessage on this queue, and nothing else.",
    more: [ "When the queue has a KMS key", "It also needs kms:GenerateDataKey and kms:Decrypt on that key." ])

  validates :queue_url, format: { with: /\A(?:#{Regexp.union([ QUEUE_URL, Rails.configuration.x.destinations.stand_in ].compact)})\z/, message: "must look like https://sqs.us-east-1.amazonaws.com/123456789012/orders" }

  # No pace: a FIFO queue takes 300 messages a second, and a standard one many more.
  # https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html
  def self.title = "SQS queue"
  def self.who = "SQS"
  def self.taken = "queued"

  def preview(message)
    sent = JSON.parse(request_for(message).body)
    about = { "Queue" => queue_name, "Group" => sent["MessageGroupId"], "Deduplication ID" => sent["MessageDeduplicationId"], **sent["MessageAttributes"].transform_values { it["StringValue"] } }

    { **super, about: about.compact }
  end

  private
    def queue_name = queue_url.split("/").last
    def fifo? = queue_name.end_with?(".fifo")

    def request_for(message)
      uri = uri_of(queue_url)
      body = { QueueUrl: queue_url, MessageBody: text_for(message), MessageAttributes: attributes_of(message), **order_of(message) }
      headers = { "content-type" => "application/x-amz-json-1.0", "x-amz-target" => "AmazonSQS.SendMessage" }

      signed("POST", uri.merge("/"), headers, JSON.generate(body), service: "sqs", region: uri.host[/\Asqs\.([a-z0-9-]+)\./, 1] || "us-east-1")
    end

    # A transform can be JavaScript of a person, so this takes nothing for granted that edges.js checked.
    def text_for(message)
      text = body_in(message.payload)
      raise Destination::Unsendable, "The body has a character that a queue cannot hold, such as a control character." if text.match?(UNHELD)

      size = text.bytesize + attributes_of(message).sum { |name, attribute| name.bytesize + attribute.values.sum(&:bytesize) }
      raise Destination::Unsendable, "The message is larger than the 1 MiB that a queue takes." if size > SIZE
      text
    end

    def attributes_of(message)
      { "postie-event" => message.event.id.to_s, "postie-source" => message.event.source.name.squish.gsub(UNHELD, ""), "postie-delivery" => message.id }
        .compact_blank.transform_values { { "DataType" => "String", "StringValue" => it } }
    end

    # Messages of one group reach the consumer in order, so a FIFO queue wants a group for each.
    def order_of(message)
      group = message.payload["group"].to_s.presence
      raise Destination::Unsendable, "A group is at most 128 letters, digits and marks, without spaces." unless group.nil? || group.match?(GROUP)

      if fifo?
        { MessageGroupId: group || message.event.source.name.parameterize.first(128).presence || "postie", MessageDeduplicationId: message.id }
      else
        { MessageGroupId: group }.compact
      end
    end

    # Such as "com.amazonaws.sqs#QueueDoesNotExist".
    def error_in(body)
      value_in(body, "__type").to_s.split("#").last
    end

    def meaning(code, body)
      case error_in(body)
      when "QueueDoesNotExist", "AWS.SimpleQueueService.NonExistentQueue" then "No queue is at this URL. Someone deleted it, or it is in another region."
      when "InvalidMessageContents" then "The message has a character that a queue cannot hold."
      when "AccessDenied", "AccessDeniedException" then "It does not let this access key send to the queue. The key needs sqs:SendMessage there."
      when "KmsAccessDenied" then "The access key may not use the KMS key of the queue. It needs kms:GenerateDataKey and kms:Decrypt."
      when *SLOW_DOWN then "It asked postie to slow down."
      else code.in?(200..299) ? "Your consumer reads it from there." : super
      end
    end

    def fault(code, body)
      error_in(body).in?(%w[ QueueDoesNotExist AWS.SimpleQueueService.NonExistentQueue ]) ? :setup : super
    end
end
