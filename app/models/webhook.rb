# One request to the URL of a source, before postie knows whether it becomes an event.
class Webhook
  include JsonBody

  MAX_BODY_SIZE = 10.megabytes

  attr_reader :request_method, :query_string, :headers, :body, :size

  # The names of the headers are in lower case. A body over MAX_BODY_SIZE is nil, and size says how large it was.
  def initialize(request_method: "POST", query_string: "", headers: {}, body: nil, size: body.to_s.bytesize)
    @request_method, @query_string, @headers, @body, @size = request_method, query_string, headers, body, size
  end

  def payload
    @payload ||= super
  end

  # The keys of the payload, when it has keys.
  def fields
    payload.is_a?(Hash) ? payload : {}
  end
end
