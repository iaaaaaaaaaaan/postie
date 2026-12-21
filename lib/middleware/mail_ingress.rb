require_relative "mail_ingress/form"

# Reads the request of a mail service, or of a mail server, for the controllers of Action Mailbox. Rack and Rails would read all of
# it before a controller asks who sent it, and take seconds for some. This reads nothing of a request without the right password.
# Mailgun and Mandrill have no password but sign the form, so of theirs it hands on the mail only when the signature is right.
class MailIngress
  PATH = %r{\A/+rails/+action_mailbox/+(\w+)/}
  KEYS = { "mailgun" => [ :mailgun_signing_key, "MAILGUN_INGRESS_SIGNING_KEY" ], "mandrill" => [ :mandrill_api_key, "MANDRILL_INGRESS_API_KEY" ] }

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

  # One mail at a time, since each takes several times its size for a moment, and a few at once fill the memory of a small
  # server. Another one waits before postie reads it, and gets 503 when the wait ends, so that its sender sends it again. Ruby
  # frees a string only when it collects garbage, which it does after tens of MB of new strings, so the copies of one mail would
  # still be there when the next one comes, and with them a mail of 9 MB takes 100 MB more. postie collects them at the end of
  # each turn instead, in about 30 ms.
  TURN = Thread::Queue.new([ :turn ])
  cattr_accessor :longest_wait, default: 10.seconds

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless ingress = env["PATH_INFO"][PATH, 1]

    # The error for a request that Rails cannot read quotes it, with the address of a source.
    env["action_dispatch.log_rescued_responses"] = false
    request = Rack::Request.new(env)

    # Rails fails on a form of Mandrill without a signature.
    return [ 401, {}, [] ] if ingress == "mandrill" && request.post? && allowed?(request, ingress) && !request.has_header?("HTTP_X_MANDRILL_SIGNATURE")

    status, headers, body = read(request, ingress) { @app.call(env) }

    # Mailgun and Postmark send a mail again after any other answer than 200, and Rails answers 204.
    [ status == 204 ? 200 : status, headers, body ]
  rescue Unreadable => error
    Rails.logger.error "postie could not read a mail from #{ingress}: #{error.message}"
    [ 400, { "content-type" => "text/plain" }, [ "#{error.message}\n" ] ]
  end

  private
    # What is behind this finds no body, or the one that it read here, and no mail of a form that the key of the service did not
    # sign. So a controller refuses a stranger as it always does, and nothing else has to know how long a mail can be. Of a
    # form, it reads only where the mail is, before the mail waits for its turn.
    def read(request, ingress, &)
      input = request.body if allowed?(request, ingress)

      if request.media_type == "message/rfc822" && !KEYS.key?(ingress)
        in_turn(input) { hand_on request, body: input&.read(LONGEST[ingress]), & }
      elsif ingress == "postmark"
        in_turn(input) { hand_on request, fields: fields_of_json(input&.read(LONGEST[ingress]).to_s), & }
      else
        form = Form.new(LONGEST[ingress], (request.media_type_params["boundary"].to_s if request.media_type == "multipart/form-data"))
        form.read input
        mail = input && (!KEYS.key?(ingress) || signed?(request, ingress, form))
        in_turn(mail) { hand_on request, fields: form.pairs(mail:), & }
      end
    ensure
      form&.close
    end

    # A request without a mail, as from a stranger, waits for nothing.
    def in_turn(mail, &)
      return yield unless mail

      unless (turn = TURN.pop(timeout: longest_wait))
        Rails.logger.warn "postie answered 503 to a mail, because it read others for #{longest_wait.inspect}"
        return [ 503, { "content-type" => "text/plain", "retry-after" => "60" }, [ "postie is reading other mails. Send this one again later.\n" ] ]
      end

      begin
        yield
      ensure
        GC.start
        TURN << turn
      end
    end

    def hand_on(request, body: nil, fields: nil)
      request.set_header Rack::RACK_INPUT, StringIO.new(body.to_s)
      request.delete_header "CONTENT_LENGTH"
      request.set_header Rack::RACK_REQUEST_FORM_PAIRS, fields.to_a.select { |name, value| needed?(name, value) }
      yield
    ensure
      # The mail is in the database now, or its sender sends it again. Ruby frees a cleared string at once.
      body&.clear
      fields&.each { |name, value| value.clear if MAILS.include?(name) }
    end

    def allowed?(request, ingress)
      ActionMailbox.ingress.to_s == ingress && (KEYS.key?(ingress) ? key(ingress).present? : password?(request))
    end

    def key(ingress)
      name, variable = KEYS.fetch(ingress)
      Rails.application.credentials.dig(:action_mailbox, name) || ENV[variable]
    end

    # As the controller checks it again, with the mail.
    def signed?(request, ingress, form)
      if ingress == "mailgun"
        timestamp, token, signature = form.fields.values_at("timestamp", "token", "signature")
        timestamp && token && signature &&
          ActionMailbox::Ingresses::Mailgun::InboundEmailsController::Authenticator.new(key: key(ingress), timestamp:, token:, signature:).authenticated?
      else
        mac = OpenSSL::HMAC.new(key(ingress), "SHA1") << ActionDispatch::Request.new(request.env).url
        form.each_piece_by_name { mac << it }
        ActiveSupport::SecurityUtils.secure_compare(request.get_header("HTTP_X_MANDRILL_SIGNATURE").to_s, Base64.strict_encode64(mac.digest))
      end
    rescue ArgumentError # A timestamp that is no number, which the controller answers.
      false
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

    # Never of a stranger, because JSON.parse can take any time. Its error quotes the mail.
    def fields_of_json(json)
      return if json.empty?
      raise Unreadable, "The JSON has more than #{MOST_OBJECTS} objects." if json.count("{") > MOST_OBJECTS

      fields = JSON.parse(json.force_encoding(Encoding::UTF_8))
      raise Unreadable, "The JSON is not an object." unless fields.is_a?(Hash)

      fields.slice(*MAILS, *FIELDS).transform_values { +it.to_s } # Not the files, which Postmark sends too. It clears the mail.
    rescue JSON::ParserError
      raise Unreadable, "The body is not JSON."
    end
end
