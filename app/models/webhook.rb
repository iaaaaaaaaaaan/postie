# One request to the URL of a source, before postie knows whether it becomes an event.
class Webhook
  MAX_BODY_SIZE = 25.megabytes

  attr_reader :request_method, :url, :old_url_id, :query_string, :headers, :body, :size

  # The names of the headers are in lower case. A body over MAX_BODY_SIZE is nil, and size says how large it was. A webhook
  # to a URL that its source replaced has the id of that RetiredCredential. One that postie made itself can come with its
  # reading. A sample is one that postie made as a sender of some kind would, so it does not say what sends to a source.
  def initialize(request_method: "POST", url: nil, old_url_id: nil, query_string: "", headers: {}, body: nil, size: body.to_s.bytesize, reading: nil, sample: false)
    @request_method, @url, @old_url_id, @query_string = request_method, url, old_url_id, query_string
    @headers, @body, @size, @reading, @sample = headers, body, size, reading, sample
  end

  def sample?
    @sample
  end

  # The same request with one more header.
  def with_header(name, value)
    Webhook.new(request_method:, url:, old_url_id:, query_string:, headers: headers.merge(name => value), body:, size:, sample: sample?)
  end

  # The URLs that the sender can mean, for a signature that covers the URL: the one that the request names, and the one
  # at the address that postie has in its configuration, which a proxy can hide.
  def urls
    configured = Rails.application.routes.url_helpers.root_url.chomp("/")

    [ url, url&.sub(%r{\Ahttps?://[^/]+}, configured) ].uniq
  end

  def query
    @query ||= Rack::Utils.parse_query(query_string)
  rescue Rack::QueryParser::InvalidParameterError, Rack::QueryParser::QueryLimitError
    @query = {}
  end

  # Without the secret that some senders give with their check of the URL.
  def headers_to_keep
    headers.except("x-hook-secret")
  end

  # A Reading, or an Unreadable.
  def reading
    @reading ||= Reading.of(body.to_s, headers["content-type"])
  end

  # The keys of the body, when postie can read it and it has keys.
  def fields
    @fields ||= (payload = reading.payload if reading.is_a?(Reading)).is_a?(Hash) ? payload : {}
  end

  # Lets go of the payload that the reading parsed, which takes several times the size of the body.
  def forget_fields
    @fields = nil
    @reading = Reading.new(reading.read_as, reading.body) if reading.is_a?(Reading)
  end

  # A value inside the body, or nil when there is none on this path.
  def dig(*path)
    path.reduce(fields) do |value, key|
      value[key] if key.is_a?(Integer) ? value.is_a?(Array) : value.is_a?(Hash)
    end
  end
end
