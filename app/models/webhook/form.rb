class Webhook::Form
  # JSON is about half as large again in a form, so Rack's own limit of 4 MiB would refuse JSON of less than 3 MiB.
  PARSER = Rack::QueryParser.make_default(Rack::Utils.param_depth_limit, bytesize_limit: Webhook::MAX_BODY_SIZE)

  def initialize(body)
    @body = body
  end

  def read
    if json
      json
    elsif excess_of_json
      Webhook::Unreadable.new(400, excess_of_json)
    else
      Webhook::Reading.new("form", JSON.generate(fields))
    end
  rescue Rack::QueryParser::QueryLimitError
    Webhook::Unreadable.new(400, "The form is too large. postie reads at most 4,096 fields.")
  rescue Rack::QueryParser::InvalidParameterError
    Webhook::Unreadable.new(400, "The form has a % that stands for no character.")
  rescue JSON::GeneratorError
    Webhook::Unreadable.new(400, "The form is not in UTF-8.")
  end

  private
    def json
      @json ||= payload_field&.with_checked_payload
    end

    def excess_of_json
      @excess_of_json ||= payload_field&.excess
    end

    def payload_field
      return unless fields.one? && fields["payload"].is_a?(String)

      field = Webhook::Reading.new("payload", fields["payload"])
      field if field.like_json?
    end

    def fields
      @fields ||= PARSER.parse_query(@body) { |text| unescape(text) }.transform_values { |value| texts_of(value) }
    end

    def texts_of(value)
      if value.is_a?(Array)
        value.map(&:to_s)
      else
        value.to_s
      end
    end

    # Rack looks for a stray % with a regular expression, which can hold up other requests for a second over 25 MiB.
    # CGI keeps a stray % as it is, and makes the text 2 bytes shorter for each other one.
    def unescape(text)
      decoded = CGI.unescape(text, Encoding::UTF_8)
      stray = text.bytesize - decoded.bytesize != text.count("%") * 2
      raise Rack::QueryParser::InvalidParameterError if stray

      decoded
    end
end
