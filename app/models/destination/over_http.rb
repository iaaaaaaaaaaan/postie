require "net/http"

# Sends a message as one HTTP request. A kind says what the request is (request_for), which of its values
# postie must not keep (secrets), and, when a 2xx is not enough, which answers it counts as delivered.
module Destination::OverHttp
  extend ActiveSupport::Concern

  # `secrets` are those that only this request knows, next to the ones of the destination.
  Request = Data.define(:method, :uri, :headers, :body, :secrets) { def initialize(secrets: [], **) = super }

  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }
  READ_LIMIT = 64.kilobytes
  PLAIN_OR_ESCAPED_SLASH = %r{\\*/|%2F}i
  FILTERED = "[FILTERED]"
  MASK = "••••••••"
  CREDENTIALS = /authorization|\bauth\b|cookie|token|secret|password|(?<!idempotency-)key\b/
  SHORT = 4 # characters. A shorter secret is in too many other texts to take it out of all of them.

  def deliver(message)
    request = request_for(message)

    begin
      response, body = send_out(request)
      exchange = exchange(request, response_code: response.code.to_i, response_body: clean(body, kept_out(request)))

      case response
      when Net::HTTPTooManyRequests then Destination::Retry.new(exchange, wait_for(response, body))
      when Net::HTTPServerError then Destination::Retry.new(exchange, nil)
      else
        if accepts?(response) then Destination::Delivered.new(exchange, root_in(body))
        elsif refuses?(response) then Destination::Rejected.new(exchange)
        else Destination::Retry.new(exchange, nil)
        end
      end
    rescue Timeout::Error
      Destination::Retry.new(unanswered(request, "#{who.upcase_first} did not answer in time."), nil)
    rescue SystemCallError, SocketError, IOError => error
      Destination::Retry.new(unanswered(request, "The request to #{who} failed. #{error.message}"), nil)
    rescue => error
      unanswered = unanswered(request, "The request to #{who} failed. #{error.message}")
      refuses?(nil) ? Destination::Rejected.new(unanswered) : Destination::Retry.new(unanswered, nil)
    end
  end

  # The request that would go out now, as postie shows it.
  def preview(message)
    shown(request_for(message))
  end

  # An answer in words: what it was, and what it means when it is not a good one.
  def explain(code, body = nil)
    answer = "#{[ who.upcase_first, "answered", code, Rack::Utils::HTTP_STATUS_CODES[code] ].compact.join(" ")}."

    [ answer, meaning(code, body) ].compact.join(" ")
  end

  private
    # A URL that a request goes to. The error of URI quotes it, secrets and all, so that error ends here, without a
    # trace in the next one. A form refuses such a URL, but a row can be older than its form.
    def uri_of(url)
      URI.parse(url)
    rescue URI::Error
      raise Destination::Unsendable, "postie cannot read the URL of #{name}. Edit this destination and paste the URL again.", cause: nil
    end

    # A kind says what its own answers mean, and leaves the rest to this.
    def meaning(code, body)
      case code
      when 200..299 then nil
      when 300..399 then "It points to another URL, and postie follows no redirect. Use the URL that it points to."
      when 400, 422 then "It does not take this message."
      when 401 then "It refused postie's credentials."
      when 403 then "It does not let postie in."
      when 404, 410 then "Nothing is at this URL. The route moved or is gone."
      when 429 then "It asked postie to slow down."
      when 500..599 then "It failed on its side."
      else "It refused the message."
      end
    end

    # An answer in short, for a destination that is down.
    def status_line(exchange)
      [ exchange.response_code, Rack::Utils::HTTP_STATUS_CODES[exchange.response_code] ].compact.join(" ")
    end

    # What a follow-up needs to join the thread of the message that was just taken.
    def root_in(body) = nil

    # One value of a JSON answer, or nil when the answer has another shape.
    def value_in(body, *path)
      answer = JSON.parse(body.to_s)
      answer.dig(*path) if answer.is_a?(Hash)
    rescue JSON::ParserError, EncodingError, TypeError
      nil
    end

    # The request as postie shows and keeps it.
    def shown(request)
      kept_out = kept_out(request)
      headers = request.headers.to_h { |name, value| [ name, masked(name, clean(value, kept_out, MASK)) ] }

      { request_line: clean("#{request.method} #{request.uri}", kept_out, MASK), request_headers: headers, request_body: clean(request.body, kept_out) }
    end

    def masked(name, value)
      credential?(name) && value.exclude?(MASK) ? MASK : value
    end

    # A transform can set a credential of its own, which is in no setup.
    def credential?(name)
      name.match?(CREDENTIALS)
    end

    def accepts?(response)
      response.is_a?(Net::HTTPSuccess)
    end

    # Whether another try would get the same answer, or fail the same way when there was none.
    def refuses?(response) = true

    # The IP address to connect to, for a kind that looks it up itself.
    def address_of(uri) = nil

    # An answer may never end, so postie stops at READ_LIMIT, or when the time for an answer is over. Without
    # max_retries, Net::HTTP would send a PUT or a DELETE that got no answer a second time on its own.
    def send_out(request)
      uri = request.uri
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https", ipaddr: address_of(uri), max_retries: 0, **TIMEOUTS) do |http|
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
      exchange(request, error: clean(error, kept_out(request)).squish.truncate(300))
    end

    # How long the other side asks to wait, or nil when it does not say.
    def wait_for(response, body) = seconds(response["retry-after"])

    # A wait that is longer than postie keeps a delivery is as good as none.
    def seconds(text)
      [ text.to_i, 1 ].max.seconds if text&.match?(/\A\d+\z/) && text.to_i <= Delivery::GIVE_UP_AFTER
    end

    # PostgreSQL stores only UTF-8 without null characters.
    def clean(text, kept_out, filtered = FILTERED)
      text.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(kept_out, filtered)
    end

    # The secrets as they are, and as JSON and a URL write them.
    def kept_out(request)
      forms = [ *secrets, *request.secrets, *credentials_in(request.headers) ].compact_blank.reject { it.size < SHORT }.flat_map { [ it, JSON.generate(it)[1..-2], ERB::Util.url_encode(it) ] }.uniq.sort_by { -it.size }

      Regexp.union(forms.map { |form| Regexp.new(form.split("/", -1).map { Regexp.escape(it) }.join(PLAIN_OR_ESCAPED_SLASH.to_s)) })
    end

    # The credentials that a request carries. An endpoint can also repeat a part of one: the token after "Bearer",
    # the password in "Basic", or the value of a cookie.
    def credentials_in(headers)
      headers.select { |name, _| credential?(name) }.flat_map do |name, value|
        scheme, credential = value.split(/ +/, 2) if name.end_with?("authorization")
        credential ||= value
        password = credential.unpack1("m").force_encoding(Encoding::UTF_8).scrub.split(":", 2).last if scheme&.casecmp?("basic")

        [ credential, password, *credential.scan(/=\s*"?([^;,\s"]+)/).flatten ]
      end
    end
end
