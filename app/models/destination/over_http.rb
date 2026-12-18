require "net/http"

# Sends a message as one HTTP request. A kind says what the request is (request_for), which of its values
# postie must not keep (secrets), and, when a 2xx is not enough, which answers it counts as delivered.
module Destination::OverHttp
  extend ActiveSupport::Concern

  Request = Data.define(:method, :uri, :headers, :body)

  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }
  READ_LIMIT = 64.kilobytes
  PLAIN_OR_ESCAPED_SLASH = %r{\\*/|%2F}i
  FILTERED = "[FILTERED]"
  MASK = "••••••••"

  def deliver(message)
    request = request_for(message)

    begin
      response, body = send_out(request)
      exchange = exchange(request, response_code: response.code.to_i, response_body: clean(body))

      case response
      when Net::HTTPTooManyRequests then Destination::Retry.new(exchange, retry_after(response["retry-after"]))
      when Net::HTTPServerError then Destination::Retry.new(exchange, nil)
      else (accepts?(response) ? Destination::Delivered : Destination::Rejected).new(exchange)
      end
    rescue Timeout::Error
      Destination::Retry.new(unanswered(request, "#{who.upcase_first} did not answer in time."), nil)
    rescue SystemCallError, SocketError, IOError => error
      Destination::Retry.new(unanswered(request, "The request to #{who} failed. #{error.message}"), nil)
    rescue => error
      Destination::Rejected.new(unanswered(request, "The request to #{who} failed. #{error.message}"))
    end
  end

  # The request as postie shows and keeps it.
  def shown(request)
    { request_line: clean("#{request.method} #{request.uri}", MASK), request_headers: request.headers.transform_values { clean(it, MASK) }, request_body: clean(request.body) }
  end

  private
    def accepts?(response)
      response.is_a?(Net::HTTPSuccess)
    end

    # An answer may never end, so postie stops at READ_LIMIT, or when the time for an answer is over.
    def send_out(request)
      uri = request.uri
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) do |http|
        http.request(Net::HTTPGenericRequest.new(request.method, true, true, uri.request_uri, request.headers), request.body) do |response|
          body = "".b
          response.read_body do |chunk|
            body << chunk
            return response, body if body.bytesize > READ_LIMIT || Process.clock_gettime(Process::CLOCK_MONOTONIC) - started > TIMEOUTS[:read_timeout]
          end
          return response, body
        end
      end
    end

    def exchange(request, response_code: nil, response_body: nil, error: nil)
      Destination::Exchange.new(**shown(request), response_code:, response_body:, error:)
    end

    def unanswered(request, error)
      exchange(request, error: clean(error).squish.truncate(300))
    end

    def retry_after(header)
      [ header.to_i, 1 ].max.seconds if header&.match?(/\A\d+\z/)
    end

    # PostgreSQL stores only UTF-8 without null characters.
    def clean(text, filtered = FILTERED)
      text.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(kept_out, filtered)
    end

    # The secrets as they are, and as JSON and a URL write them.
    def kept_out
      forms = secrets.compact_blank.flat_map { [ it, JSON.generate(it)[1..-2], ERB::Util.url_encode(it) ] }.uniq.sort_by { -it.size }

      Regexp.union(forms.map { |form| Regexp.new(form.split("/", -1).map { Regexp.escape(it) }.join(PLAIN_OR_ESCAPED_SLASH.to_s)) })
    end
end
