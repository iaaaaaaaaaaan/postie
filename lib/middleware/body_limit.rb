# Rack and Rails read the parameters of a request before postie knows who sent it, so only a webhook may have a long body.
# HooksController reads that itself.
class BodyLimit
  MAX_SIZE = 512 * 1024 # bytes. The longest form has a transform, whose 64 KB can take three times as much there.
  WEBHOOKS = %r{\A/+hooks/}

  def initialize(app)
    @app = app
  end

  def call(env)
    if WEBHOOKS.match?(env["PATH_INFO"])
      env[Rack::RACK_REQUEST_FORM_PAIRS] ||= [] # so that Rack::MethodOverride does not read the webhook
    elsif env["CONTENT_LENGTH"].to_i > MAX_SIZE
      return refuse(413, "This request is larger than #{MAX_SIZE / 1024} KB, which is more than postie reads.")
    end

    @app.call(env)
  rescue Rack::BadRequest
    refuse 400, "postie cannot read the form in this request."
  end

  private
    # Turbo would load the page again for an answer in HTML, and a person would lose what they wrote.
    def refuse(status, reason)
      [ status, { "content-type" => "text/plain" }, [ "#{reason}\n" ] ]
    end
end
