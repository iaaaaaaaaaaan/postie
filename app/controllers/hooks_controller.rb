# ActionController::Base parses the body first, so Rails would log it and refuse JSON sent as a form. So would a call to params.
class HooksController < ActionController::Metal
  SKIPPED_HEADERS = %w[ HTTP_AUTHORIZATION HTTP_PROXY_AUTHORIZATION HTTP_COOKIE ]

  def create
    source, old_url = Source.at(request.path_parameters[:token])

    # Whoever mails a source knows its token, but gets no second way in.
    if source && !source.mail?
      webhook = received_webhook(old_url_id: old_url&.id)

      case source.receive(webhook)
      in Event => event
        @event = event
        reply(**Source::Kind.of(webhook).receipt.to_h)
      in Source::Handshake::Answer(status:, body:, headers: answered)
        headers.merge!(answered)
        reply status:, body:
      in Source::Intake::Refusal(status:, reason:)
        headers["allow"] = "POST" if status == 405
        reply status:, body: "#{reason}\n"
      end
    else
      reply status: :not_found, body: "No source has this URL.\n"
    end
  end

  # The server closes the body once it has sent the answer.
  def to_a
    status, headers, body = super
    [ status, headers, @event ? Rack::BodyProxy.new(body) { Rails.error.handle { @event.answered } } : body ]
  end

  private
    def reply(status:, body:, content_type: "text/plain")
      self.status = status
      self.content_type = content_type
      self.response_body = body
    end

    # A body over the limit is not read.
    def received_webhook(**)
      size = request.content_length

      Webhook.new(
        request_method: request.request_method, url: utf8(request.original_url).scrub,
        query_string: utf8(request.query_string).scrub, headers: received_headers,
        size:, body: (utf8(request.raw_post.to_s) unless size > Webhook::MAX_BODY_SIZE), **
      )
    end

    def received_headers
      names = request.env.keys.grep(/\AHTTP_|\ACONTENT_(TYPE|LENGTH)\z/) - SKIPPED_HEADERS

      names.to_h { |name| [ name.delete_prefix("HTTP_").downcase.tr("_", "-"), utf8(request.env[name]).scrub ] }
    end

    def utf8(bytes)
      bytes.dup.force_encoding(Encoding::UTF_8)
    end
end
