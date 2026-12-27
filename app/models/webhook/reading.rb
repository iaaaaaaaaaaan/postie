class Webhook::Reading < Data.define(:read_as, :body)
  include JsonBody

  def self.of(body, content_type)
    Webhook::Reader.new(body, content_type).read
  end

  def initialize(read_as:, body:, payload: nil)
    @payload = payload
    super(read_as:, body:)
  end

  def payload(**options)
    if @payload.nil? || options.any?
      super
    else
      @payload
    end
  end

  # A regular expression over 24 MB of spaces takes 1 GB, and so do present? and blank?.
  def like_json?
    body.lstrip.start_with?("[", "{", '"')
  end

  def with_checked_payload
    self.class.new(read_as:, body:, payload: checked_payload) if body.valid_encoding? && !too_many_lists?
  rescue JSON::ParserError
    nil
  end
end
