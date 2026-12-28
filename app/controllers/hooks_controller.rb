# ActionController::Base parses the body first, so Rails would log it, and refuse JSON that is sent as a form.
# So would a call to params.
class HooksController < ActionController::Metal
  SECRET_HEADERS = %w[ HTTP_AUTHORIZATION HTTP_PROXY_AUTHORIZATION HTTP_COOKIE ]

  def create
    source, old_url = Source.at(request.path_parameters[:token])

    if source
      webhook = received_webhook(old_url)
      let_other_requests_run if waits_for_certificate?(webhook)
      reply_to source.receive(webhook)
    else
      reply status: :not_found, body: "No source has this URL.\n"
    end
  ensure
    ApplicationRecord.drop_buffers if request.content_length.to_i > Transform::LARGE_EVENT
  end

  private
    # Many large bodies at once would take all memory of the server.
    def waits_for_certificate?(webhook)
      Source::Kind.of(webhook).signs_with_certificate? && !Transform.large?(webhook.size)
    end

    # https://puma.io/puma/Puma/DSL.html#max_io_threads-instance_method
    def let_other_requests_run
      request.env["puma.mark_as_io_bound"]&.call
    end

    def reply_to(outcome)
      case outcome
      when Event
        reply status: :accepted, body: "Accepted.\n"
      when UrlCheck
        reply status: outcome.status, body: ""
      when Webhook::Refusal
        headers["allow"] = "POST" if outcome.status == 405
        reply status: outcome.status, body: "#{outcome.reason}\n"
      else
        raise "postie has no answer for #{outcome.inspect}."
      end
    end

    def reply(status:, body:)
      self.status = status
      self.content_type = "text/plain"
      self.response_body = body
    end

    def received_webhook(old_url)
      Webhook.new(
        request_method: request.request_method,
        query_string: utf8(request.query_string).scrub,
        headers: received_headers,
        size: request.content_length,
        body: body_within_the_limit,
        old_url_id: old_url&.id
      )
    end

    def received_headers
      names = request.env.keys.grep(/\AHTTP_|\ACONTENT_(TYPE|LENGTH)\z/) - SECRET_HEADERS

      names.to_h do |name|
        [ name.delete_prefix("HTTP_").downcase.tr("_", "-"), utf8(request.env[name]).scrub ]
      end
    end

    def body_within_the_limit
      utf8(request.raw_post.to_s) unless request.content_length > Webhook::MAX_BODY_SIZE
    end

    def utf8(bytes)
      bytes.dup.force_encoding(Encoding::UTF_8)
    end
end
