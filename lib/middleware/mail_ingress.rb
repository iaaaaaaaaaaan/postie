require "cgi/escape"

# Reads the request of a mail service, or of a mail server, for the controllers of Action Mailbox. Rack and Rails would read all of
# it before a controller asks who sent it, and take seconds for some. This reads nothing of a request without the right password.
# Mailgun and Mandrill have no password but sign the form, so of theirs it reads only what it can read at once.
class MailIngress
  PATH = %r{\A/+rails/+action_mailbox/+(\w+)/}
  SIGNED = %w[ mailgun mandrill ]

  # Bytes of a request. A mail that needs more is over the limit of one, also when only the first part of it is here. A service
  # takes mails of 25 to 35 MB, and Postmark sends the files of a mail twice.
  LONGEST = Hash.new(64 * 1024 * 1024).merge!("postmark" => 128 * 1024 * 1024)

  # What the controllers need. The services send more, such as the subject in the charset of the mail, which Rails refuses.
  MAILS = %w[ body-mime email mandrill_events RawEmail ]
  FIELDS = %w[ recipient timestamp token signature envelope OriginalRecipient ]
  LONGEST_FIELD = 4096 # bytes. The time to read a number, such as the timestamp, grows with the square of its digits.
  MOST_FIELDS = 4096 # Mailgun sends each header of a mail in a field of its own.
  MOST_OBJECTS = 1_000_000 # Postmark makes an object of each header, and a stranger can write any number of them.

  Unreadable = Class.new(StandardError)

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless ingress = env["PATH_INFO"][PATH, 1]

    # The error for a request that Rails cannot read quotes it, with the address of a source.
    env["action_dispatch.log_rescued_responses"] = false
    read Rack::Request.new(env), ingress
    status, headers, body = @app.call(env)

    # Mailgun and Postmark send a mail again after any other answer than 200, and Rails answers 204.
    [ status == 204 ? 200 : status, headers, body ]
  rescue Unreadable => error
    Rails.logger.error "postie could not read a mail from #{ingress}: #{error.message}"
    [ 400, { "content-type" => "text/plain" }, [ "#{error.message}\n" ] ]
  end

  private
    # What is behind this finds no body, or the one that it read here. So a controller refuses a stranger as it always does, and
    # nothing else has to know how long a mail can be.
    def read(request, ingress)
      body = allowed?(request, ingress) ? request.body&.read(LONGEST[ingress]).to_s : ""
      raw = request.media_type == "message/rfc822"
      fields = ingress == "postmark" ? fields_of_json(body) : fields_of_form(body, request) unless raw

      request.set_header Rack::RACK_INPUT, StringIO.new(raw ? body : "")
      request.delete_header "CONTENT_LENGTH"
      request.set_header Rack::RACK_REQUEST_FORM_PAIRS, fields.to_a.select { |name, value| needed?(name, value) }
    end

    def allowed?(request, ingress)
      ActionMailbox.ingress.to_s == ingress && (SIGNED.include?(ingress) || password?(request))
    end

    # As Action Mailbox checks it, which does so again.
    def password?(request)
      known = Rails.application.credentials.dig(:action_mailbox, :ingress_password) || ENV["RAILS_INBOUND_EMAIL_PASSWORD"]

      known.present? && ActionController::HttpAuthentication::Basic.authenticate(ActionDispatch::Request.new(request.env)) do |_, given|
        ActiveSupport::SecurityUtils.secure_compare(given.to_s, known)
      end
    end

    def needed?(name, value)
      MAILS.include?(name) || FIELDS.include?(name) && value.bytesize <= LONGEST_FIELD
    end

    # Rack reads at most 4 MiB of a form and 16 MiB of the fields of one with parts, for the whole app, and its error for a broken one
    # quotes it.
    def fields_of_form(form, request)
      if request.media_type == "multipart/form-data"
        "\r\n#{form}".split("\r\n--#{request.media_type_params["boundary"]}", MOST_FIELDS).filter_map do |part|
          head, value = part.split("\r\n\r\n", 2)
          [ head[/\bname="?([\w-]+)/n, 1], value.force_encoding(Encoding::UTF_8) ] if value
        end
      else
        form.split("&", MOST_FIELDS).filter_map do |field|
          name, value = field.split("=", 2)
          [ name, CGI.unescape(value) ] if value
        end
      end
    end

    # Never of a stranger, because JSON.parse can take any time. Its error quotes the mail.
    def fields_of_json(json)
      return if json.empty?
      raise Unreadable, "The JSON has more than #{MOST_OBJECTS} objects." if json.count("{") > MOST_OBJECTS

      fields = JSON.parse(json.force_encoding(Encoding::UTF_8))
      raise Unreadable, "The JSON is not an object." unless fields.is_a?(Hash)

      fields.slice(*MAILS, *FIELDS).transform_values(&:to_s) # Not the files, which Postmark sends too.
    rescue JSON::ParserError
      raise Unreadable, "The body is not JSON."
    end
end
