# The body of a webhook as JSON, and how postie read it. An event holds JSON, whatever its sender sends.
#
#   json     the body is JSON, whatever its content type says
#   form     form fields, each name with its value, or with a list when it came more than once
#   payload  a form with one field, payload, that holds the JSON. GitHub can send this.
#   text     plain text, as one string
class Webhook::Reading < Data.define(:read_as, :body)
  include JsonBody

  FORM = "application/x-www-form-urlencoded"
  TEXT = "text/plain"
  JSON_TYPE = %r{\A(application/([\w.-]+\+)?json)?\z}
  # Rack reads at most 4096 fields, since more would keep postie busy for seconds, and here as many bytes as a webhook has.
  # URL encoding makes JSON about half as large again, so Rack's own 4 MiB would refuse JSON of under 3 MiB.
  FORM_PARSER = Rack::QueryParser.make_default(Rack::Utils.param_depth_limit, bytesize_limit: Webhook::MAX_BODY_SIZE)

  class << self
    # A Reading, or a Webhook::Unreadable.
    def of(body, content_type)
      type = content_type.to_s[/\A[^;\s]*/].downcase
      json = new("json", body)
      loose = type.in?([ FORM, TEXT ])

      if !body.valid_encoding?
        unreadable "The body is not in UTF-8."
      # A number in a text stays text, or the version 2.10 would become 2.1.
      elsif (!loose || like_json?(body)) && !json.too_many_lists? && (checked = json.checked)
        checked
      elsif loose && body.include?("\0")
        unreadable "The body has a null character."
      elsif type != TEXT && like_json?(body) && (excess = json.excess)
        unreadable excess
      elsif body.blank? || type.match?(JSON_TYPE) || type == FORM && like_json?(body)
        unreadable "The body is not JSON in UTF-8."
      # curl says that every body is a form, unless it is told otherwise.
      elsif type == FORM && body.include?("=")
        form body
      elsif loose
        new("text", JSON.generate(body))
      else
        unreadable "The body came as #{type.truncate(100)}. postie reads JSON, form fields and plain text.", status: 415
      end
    end

    private
      def like_json?(body)
        body.match?(/\A\s*[\[{"]/)
      end

      def form(body)
        fields = FORM_PARSER.parse_query(body) { unescape(it) }.transform_values { |value| value.is_a?(Array) ? value.map(&:to_s) : value.to_s }
        payload = new("payload", fields["payload"]) if fields.one? && fields["payload"].is_a?(String) && like_json?(fields["payload"])

        checked = payload.checked if payload && !payload.too_many_lists?
        return checked if checked

        (excess = payload&.excess) ? unreadable(excess) : new("form", JSON.generate(fields))
      rescue Rack::QueryParser::QueryLimitError
        unreadable "The form is too large. postie reads at most 4,096 fields."
      rescue Rack::QueryParser::InvalidParameterError
        unreadable "The form has a % that stands for no character."
      rescue JSON::GeneratorError
        unreadable "The form is not in UTF-8."
      end

      # Rack decodes a field with URI's decoder, which first looks for a stray % with a regular expression. Rails ends one
      # after a second, and over a field of 25 MiB the look can take longer while other requests run. CGI.unescape has no
      # regular expression and keeps a stray % as it is. Each %XX it decodes makes the field 2 bytes shorter, so a kept %
      # leaves the field longer than that.
      def unescape(text)
        CGI.unescape(text, Encoding::UTF_8).tap do |decoded|
          raise Rack::QueryParser::InvalidParameterError if text.bytesize - decoded.bytesize != text.count("%") * 2
        end
      end

      def unreadable(reason, status: 400)
        Webhook::Unreadable.new(status, reason)
      end
  end

  # A reading keeps the payload that the check of its JSON parsed, so that postie parses a webhook once.
  def initialize(read_as:, body:, payload: nil)
    @payload = payload
    super(read_as:, body:)
  end

  def payload(**options) = @payload.nil? || options.any? ? super : @payload

  # The same reading with its payload when its body is json?, or nil.
  def checked
    self.class.new(read_as:, body:, payload: checked_payload) if body.valid_encoding?
  rescue JSON::ParserError
    nil
  end
end
