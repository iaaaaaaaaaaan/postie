# One request to the URL of a source, before postie knows whether it becomes an event.
class Webhook
  MAX_BODY_SIZE = 10.megabytes

  attr_reader :request_method, :query_string, :headers, :body, :size

  # The names of the headers are in lower case. A body over MAX_BODY_SIZE is nil, and size says how large it was.
  def initialize(request_method: "POST", query_string: "", headers: {}, body: nil, size: body.to_s.bytesize)
    @request_method, @query_string, @headers, @body, @size = request_method, query_string, headers, body, size
  end

  # A Reading, or an Unreadable.
  def reading
    @reading ||= Reading.of(body.to_s, headers["content-type"])
  end

  # The keys of the body, when postie can read it and it has keys.
  def fields
    @fields ||= reading.is_a?(Reading) && reading.payload.is_a?(Hash) ? reading.payload : {}
  end
end
