# ActionController::Base parses the body first, so Rails would log it and refuse JSON sent as a form. So would a call to params.
class HooksController < ActionController::Metal
  MAX_BODY_SIZE = 10.megabytes

  SKIPPED_HEADERS = %w[ HTTP_AUTHORIZATION HTTP_PROXY_AUTHORIZATION HTTP_COOKIE ]

  def create
    source = Source.find_by(token: request.path_parameters[:token])

    if source.nil?
      reply :not_found, "No source has this URL."
    elsif !request.post?
      headers["allow"] = "POST"
      reply :method_not_allowed, "Send the webhook with POST."
    elsif request.content_length > MAX_BODY_SIZE
      reply :content_too_large, "The body is larger than #{MAX_BODY_SIZE / 1.megabyte} MiB."
    elsif source.events.new(headers: received_headers, body: utf8(request.raw_post)).save
      reply :accepted, "Accepted."
    else
      reply :bad_request, "The body is not JSON in UTF-8."
    end
  end

  private
    def reply(status, message)
      self.status = status
      self.content_type = "text/plain"
      self.response_body = "#{message}\n"
    end

    def received_headers
      names = request.env.keys.grep(/\AHTTP_|\ACONTENT_(TYPE|LENGTH)\z/) - SKIPPED_HEADERS

      names.to_h { |name| [ name.delete_prefix("HTTP_").downcase.tr("_", "-"), utf8(request.env[name]).scrub ] }
    end

    def utf8(bytes)
      bytes.dup.force_encoding(Encoding::UTF_8)
    end
end
