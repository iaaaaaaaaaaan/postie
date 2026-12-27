class Webhook
  MAX_BODY_SIZE = 25.megabytes

  attr_reader :request_method, :query_string, :headers, :body, :size, :received_at, :old_url_id

  def initialize(
    request_method: "POST", query_string: "", headers: {}, body: nil, size: body.to_s.bytesize,
    received_at: Time.current, old_url_id: nil, sample: false
  )
    @request_method, @query_string, @headers = request_method, query_string, headers
    @body, @size, @received_at = body, size, received_at
    @old_url_id, @sample = old_url_id, sample
  end

  def sample?
    @sample
  end

  def too_large?
    size > MAX_BODY_SIZE
  end

  def with_headers(more)
    Webhook.new(
      request_method:, query_string:, headers: headers.merge(more), body:, size:, old_url_id:, sample: sample?
    )
  end

  def readable?
    reading.is_a?(Reading)
  end

  def reading
    @reading ||= Reading.of(body.to_s, headers["content-type"])
  end

  def payload
    reading.payload if readable?
  end

  def fields
    @fields ||= Hash.try_convert(payload) || {}
  end

  def forget_payload
    @fields = nil
    @reading = Reading.new(reading.read_as, reading.body) if readable?
  end
end
