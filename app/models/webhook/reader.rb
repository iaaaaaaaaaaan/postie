class Webhook::Reader
  FORM = "application/x-www-form-urlencoded"
  TEXT = "text/plain"
  JSON_TYPE = %r{\A(application/([\w.-]+\+)?json)?\z}
  READ_TYPES = "postie reads JSON, form fields and plain text."

  def initialize(body, content_type)
    @body = body
    @type = content_type.to_s[/\A[^;\s]*/].downcase
    @as_json = Webhook::Reading.new("json", body)
  end

  def read
    if !@body.valid_encoding?
      Webhook::Unreadable.new(400, "The body is not in UTF-8.")
    elsif json
      json
    elsif type_of_any_body? && @body.include?("\0")
      Webhook::Unreadable.new(400, "The body has a null character.")
    elsif excess_of_json
      Webhook::Unreadable.new(400, excess_of_json)
    elsif @body.strip.blank? || broken_json?
      Webhook::Unreadable.new(400, "The body is not JSON in UTF-8.")
    elsif @type == FORM && @body.include?("=")
      Webhook::Form.new(@body).read
    elsif type_of_any_body?
      Webhook::Reading.new("text", JSON.generate(@body))
    else
      Webhook::Unreadable.new(415, "The body came as #{@type.truncate(100)}. #{READ_TYPES}")
    end
  end

  private
    def json
      @json ||= (@as_json.with_checked_payload if !type_of_any_body? || @as_json.like_json?)
    end

    # curl says that every body is a form, unless it is told otherwise.
    def type_of_any_body?
      @type.in?([ FORM, TEXT ])
    end

    def excess_of_json
      @excess_of_json ||= (@as_json.excess if @type != TEXT && @as_json.like_json?)
    end

    def broken_json?
      @type.match?(JSON_TYPE) || (@type == FORM && @as_json.like_json?)
    end
end
