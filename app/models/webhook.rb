# One request to the URL of a source, before postie knows whether it becomes an event.
class Webhook
  MAX_BODY_SIZE = 25.megabytes

  attr_reader :request_method, :old_url_id, :query_string, :headers, :body, :size, :received_at

  # The names of the headers are in lower case. A body over MAX_BODY_SIZE is nil, and size says how large it was. A webhook
  # to a URL that its source replaced has the id of that RetiredCredential. A sample is one that postie made as a sender of
  # some kind would, so it does not say what sends to a source. received_at is for a signature that covers the time.
  def initialize(request_method: "POST", old_url_id: nil, query_string: "", headers: {}, body: nil, size: body.to_s.bytesize, received_at: Time.current, sample: false)
    @request_method, @old_url_id, @query_string = request_method, old_url_id, query_string
    @headers, @body, @size, @received_at, @sample = headers, body, size, received_at, sample
  end

  def sample?
    @sample
  end

  # The same request with more headers.
  def with_headers(more)
    Webhook.new(request_method:, old_url_id:, query_string:, headers: headers.merge(more), body:, size:, sample: sample?)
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
end
