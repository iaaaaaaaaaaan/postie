require "cgi/escape"

# Stands between a mail service, or a mail server, and the controllers of Action Mailbox.
class MailIngress
  PATH = %r{\A/+rails/+action_mailbox/}
  FORMS = [ nil, "application/x-www-form-urlencoded" ]
  LONGEST_FORM = 64 * 1024 * 1024 # bytes that postie reads. A mail that needs more is over the limit of one, also in a form.
  MOST_FIELDS = 4096 # as in Rack. Mailgun sends each header of a mail in a field of its own.

  # What the controllers read. The services send more, such as the subject in the charset of the mail, which Rails refuses.
  FIELDS = %w[ body-mime recipient timestamp token signature mandrill_events email envelope ]

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless PATH.match?(env["PATH_INFO"])

    # The error for a request that Rails cannot read quotes it, with the address of a source.
    env["action_dispatch.log_rescued_responses"] = false
    read_form Rack::Request.new(env)
    status, headers, body = @app.call(env)

    # Mailgun and Postmark send a mail again after any other answer than 200, and Rails answers 204.
    [ status == 204 ? 200 : status, headers, body ]
  end

  private
    def read_form(request)
      if request.post? && FORMS.include?(request.media_type)
        request.set_header Rack::RACK_REQUEST_FORM_PAIRS, fields_of(request.body.read(LONGEST_FORM).to_s)
      else
        request.form_pairs.select! { |name, _| FIELDS.include?(name) }
      end
    rescue Rack::BadRequest
      # Rack raises it again when Rails reads the form.
    end

    # Rack reads only 4 MiB of a form, because it takes seconds for more, and nothing of one with a broken % in it.
    def fields_of(form)
      form.split("&", MOST_FIELDS).filter_map do |field|
        name, value = field.split("=", 2)
        [ name, CGI.unescape(value) ] if value && FIELDS.include?(name)
      end
    end
end
