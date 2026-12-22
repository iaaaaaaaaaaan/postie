# A bucket of Amazon S3, or of a store that speaks its API, where each event becomes an object.
# https://docs.aws.amazon.com/AmazonS3/latest/API/API_PutObject.html
#
# postie writes only where no object is yet. So a retry after a lost answer finds its own object, and stores no second one.
class Destination::S3 < Destination
  include OverAws

  REGION = /[a-z]{2}(?:-[a-z]+)+-\d+/ # in the name of a host

  setup :bucket_url, as: :url, label: "Bucket URL", placeholder: "https://acme-events.s3.us-east-1.amazonaws.com",
    hint: "With the name of the bucket in its host or in its path, such as https://storage.example.com/events. Use http:// only inside your own network, where nobody can read the event on its way."
  setup :region, as: :text, label: "Region", optional: true, placeholder: "us-east-1",
    hint: "Only for a store of your own that wants a region. postie reads the region of Amazon S3 from the URL."
  takes_access_key(/\A[\w.-]{3,128}\z/, rule: "must be letters, digits, dots and dashes",
    hint: "Of a user that may do s3:PutObject in this bucket. When a flow sets its own keys, s3:GetObject too, so that a retry can tell its own object from another one. A bucket with a KMS key also needs kms:GenerateDataKey and kms:Decrypt on that key.")

  validates :bucket_url, web_url: true, format: { without: /\?|\s/, message: "must not have a part after ?" }
  validates :bucket_url, format: { without: %r{\Ahttps?://s3(?:[.-][^/]+)?\.amazonaws\.com(?:\.cn)?/*\z}i, message: "must have the name of the bucket in it" }
  validates :region, format: { with: /\A[a-z0-9-]{1,64}\z/i, message: "must be a name such as eu-central-1" }, allow_blank: true

  # No pace: Amazon S3 takes 3,500 objects a second.
  # https://docs.aws.amazon.com/AmazonS3/latest/userguide/optimizing-performance.html
  def self.title = "S3 bucket"
  def self.who = "the bucket"
  def self.taken = "stored"

  def deliver(message)
    stored = super
    return stored unless stored.exchange.response_code == 412

    case look_at_object(message) { |response| response["x-amz-meta-postie-delivery"] == message.id }
    in Destination::Retry => again then again
    in Destination::Delivered then Destination::Delivered.new(stored.exchange.with(error: "An earlier try had stored it already."))
    in Destination::Rejected then stored
    end
  end

  # From another delivery to the same key, or from an earlier test.
  def has_event?(message, exchange)
    exchange.response_code == 412 && look_at_object(message) { |response| response["x-amz-meta-postie-event"] == message.event.id.to_s }.is_a?(Destination::Delivered)
  end

  def preview(message)
    request = request_for(message)
    shown = super

    # A preview writes … in the ID of a delivery that is still to come, and a URL would show that as %E2%80%A6.
    { **shown, request_line: shown[:request_line].sub(ERB::Util.url_encode(message.id), message.id), about: { "Bucket" => bucket_url, "Key" => key_for(message), "Type" => request.headers["content-type"] } }
  end

  private
    def request_for(message)
      body = body_in(message.payload)
      headers = {
        "content-type" => type_of(body, message.event), "content-md5" => Digest::MD5.base64digest(body), "if-none-match" => "*",
        "x-amz-meta-postie-event" => message.event.id.to_s, "x-amz-meta-postie-delivery" => message.id
      }

      signed_for_object "PUT", message, headers, body
    end

    # S3 signs a path as it is, with nothing escaped twice and nothing tidied.
    def signed_for_object(method, message, headers, body)
      signed(method, object_uri(key_for(message)), headers, body, service: "s3", region: region_in_use, uri_escape_path: false, normalize_path: false)
    end

    # What is at the key, when something is. Only this delivery writes under a key that postie made, so that one is its own.
    def look_at_object(message, &expected)
      return Destination::Delivered.new(nil) if message.payload["key"].blank?

      outcome_of(signed_for_object("HEAD", message, {}, ""), &expected)
    end

    def object_uri(key)
      uri_of("#{needed(:bucket_url).chomp("/")}/#{key.split("/", -1).map { ERB::Util.url_encode(it) }.join("/")}")
    end

    # The same on every try, so nothing in it comes from the time of one, and the name of the source is not in it, since
    # that can change. Two connections of a source can store the same event, so the delivery is in it too.
    def key_for(message)
      key = message.payload["key"].to_s.strip.sub(%r{\A/+}, "")
      return "source-#{message.event.source_id}/#{message.event.created_at.utc.to_date}/#{message.event.id}-#{message.id}.json" if key.empty?

      raise Destination::Unsendable, "A key is at most 1,024 bytes." if key.bytesize > 1024
      raise Destination::Unsendable, "The key ends with /, so the name of the object is missing." if key.end_with?("/")
      raise Destination::Unsendable, "A key has no . or .. between its slashes, and no control characters." if key.split("/").intersect?(%w[ . .. ]) || key.match?(/[[:cntrl:]]/)
      key
    end

    def region_in_use
      region.presence || uri_of(bucket_url).host[/(?:\A|.*\.)s3([.-].*)/, 1].to_s[REGION] || "us-east-1"
    end

    def busy?(response, body)
      super || response.is_a?(Net::HTTPConflict) # with another write to the same key
    end

    # A store answers 501 to what it can never do.
    def failed?(response)
      super && !response.is_a?(Net::HTTPNotImplemented)
    end

    def error_in(body)
      body.to_s[%r{<Code>(\w+)</Code>}, 1]
    end

    def meaning(code, body)
      case error_in(body)
      when "NoSuchBucket" then "No bucket is at this URL."
      when "AccessDenied" then "It does not let this access key write here. The key needs s3:PutObject in this bucket."
      when "AuthorizationHeaderMalformed", "PermanentRedirect", "TemporaryRedirect" then "The bucket is in #{body[%r{<Region>([\w-]+)</Region>}, 1] || "another region"}, and the URL or Region here says something else."
      else
        case code
        when 200..299 then "It stored the object."
        when 409 then "Another write to this key was under way."
        when 501 then "This store cannot write only where no object is yet (If-None-Match), and postie writes over nothing."
        when 412 then "An object is at this key already, and postie writes over nothing. Give each event a key of its own."
        else super
        end
      end
    end

    def fault(code, body)
      error_in(body) == "AuthorizationHeaderMalformed" ? :setup : super
    end
end
