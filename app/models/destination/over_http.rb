require "net/http"

# Sends a message as one HTTP request. A kind says what the request is (request_for), which of its values
# postie must not keep (secrets), and, when the status does not tell, which answers count as delivered (accepts?).
module Destination::OverHttp
  extend ActiveSupport::Concern

  Request = Data.define(:uri, :headers, :body) # of a POST

  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }
  READ_LIMIT = 64.kilobytes
  PLAIN_OR_ESCAPED_SLASH = %r{\\*/|%2F}i
  FILTERED = "[FILTERED]"
  UNSEARCHED = "[postie did not keep this text, because it took too long to look for credentials in it.]"
  MASK = "••••••••"
  SHORT = 4 # characters. A shorter secret is in too many other texts to take it out of all of them.

  def deliver(message)
    request = request_for(message)
    kept_out = secrets_in_each_form
    shown = shown(request, kept_out) # before it goes out, so that it goes out once whatever this takes

    begin
      response, body = Deadline.enforce { send_out(request) }
      outcome_of response, body, answered(shown, response, clean(body, kept_out))
    rescue OutboundHttp::NotConnected => error
      Destination::Retry.new unsent(shown, failure_in_words(error, kept_out))
    rescue OutboundHttp::Refused, Net::HTTPClientException => error
      Destination::Rejected.new unsent(shown, failure_in_words(error, kept_out))
    rescue Timeout::Error
      Destination::Retry.new unanswered(shown, "#{who.upcase_first} did not answer in time.")
    rescue SystemCallError, IOError, OpenSSL::SSL::SSLError => error
      Destination::Retry.new unanswered(shown, failure_in_words(error, kept_out))
    rescue => error
      Destination::Rejected.new unanswered(shown, failure_in_words(error, kept_out))
    end
  end

  # The request that would go out now, as postie shows it.
  def preview(message)
    shown(request_for(message))
  end

  # An answer in words: what it was, and what it means when it is not a good one.
  def explain(code, body = nil)
    answer = [ who.upcase_first, "answered", code, name_of(code) ].compact.join(" ")

    [ "#{answer}.", meaning(code, body) ].compact.join(" ")
  end

  private
    def name_of(code)
      Rack::Utils::HTTP_STATUS_CODES[code]
    end

    # The error of URI has the whole URL in it, which can be a secret, and a job writes its error into the log.
    def uri_of(url)
      URI(url)
    rescue URI::Error
      raise ArgumentError, "postie cannot read the URL of destination #{id}.", cause: nil
    end

    # A kind says what its own answers mean, and leaves the rest to this.
    def meaning(code, body)
      case code
      when 200..299
        nil
      when 300..399
        "It points to another URL, and postie follows no redirect. Use the URL that it points to."
      when 400, 422
        "It does not take this message."
      when 401
        "It refused postie's credentials."
      when 403
        "It does not let postie in."
      when 404, 410
        "Nothing is at this URL. The route moved or is gone."
      when 429
        "It asked postie to slow down."
      when 500..599
        "It failed on its side."
      else
        "It refused the message."
      end
    end

    # A kind says so too when one of its answers is about something else than its status says.
    def fault(code, body)
      case code
      when 401, 403, 407
        :credential
      when 400, 409, 411..415, 422, 431
        :message
      else
        :setup
      end
    end

    # An answer in short, for a destination that is down.
    def status_line(exchange)
      [ exchange.response_code, name_of(exchange.response_code) ].compact.join(" ")
    end

    # The body of the event is JSON, as postie keeps it, and a parse of a large one takes several times its size.
    def type_of(text, event)
      return "application/json" if text == event.body

      JSON.parse(text, allow_duplicate_key: true)
      "application/json"
    rescue JSON::ParserError
      "text/plain; charset=utf-8"
    end

    # The request as postie shows and keeps it.
    def shown(request, kept_out = secrets_in_each_form)
      headers = request.headers.to_h { |name, value| [ name, masked(name, clean(value, kept_out, MASK)) ] }

      {
        request_line: clean("POST #{request.uri}", kept_out, MASK),
        request_headers: headers,
        request_body: clean(request.body, kept_out)
      }
    end

    def masked(name, value)
      credential?(name) && value.exclude?(MASK) ? MASK : value
    end

    # Whether this header signs postie in. A kind that signs in with one says which.
    def credential?(name)
      false
    end

    def outcome_of(response, body, exchange)
      case response
      when Net::HTTPServerError
        Destination::Retry.new(exchange)
      when Net::HTTPTooManyRequests
        Destination::Retry.new(exchange, wait_for(response, body))
      else
        accepts?(response) ? Destination::Delivered.new(exchange) : Destination::Rejected.new(exchange)
      end
    end

    def accepts?(response)
      response.is_a?(Net::HTTPSuccess)
    end

    # An answer may never end, so postie stops at READ_LIMIT, or when the time for an answer is over.
    def send_out(request)
      uri = request.uri
      over = seconds_on_the_clock + TIMEOUTS[:read_timeout]

      OutboundHttp.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) do |http|
        http.request_post(uri.request_uri, request.body, request.headers) do |response|
          body = "".b
          response.read_body do |chunk|
            body << chunk
            return response, body if body.bytesize > READ_LIMIT || seconds_on_the_clock > over
          end
          return response, body
        rescue Timeout::Error, SystemCallError, IOError, OpenSSL::SSL::SSLError
          return response, body # The status has said what became of the message.
        end
      end
    end

    def seconds_on_the_clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def answered(shown, response, body)
      Destination::Exchange.new(**shown, response_code: response.code.to_i, response_body: body)
    end

    # The other side had a connection, so it can have the message.
    def unanswered(shown, error)
      Destination::Exchange.new(**shown, error: error.squish.truncate(300), answer_lost: true)
    end

    def unsent(shown, error)
      Destination::Exchange.new(**shown, error: error.squish.truncate(300))
    end

    def failure_in_words(error, kept_out)
      clean("The request to #{who} failed. #{error.message}", kept_out)
    end

    # How long the other side asks to wait, or nil when it does not say.
    def wait_for(response, body)
      seconds(response["retry-after"])
    end

    # A wait that is longer than postie keeps a delivery is as good as none.
    def seconds(text)
      [ text.to_i, 1 ].max.seconds if text&.match?(/\A\d+\z/) && text.to_i <= Delivery::GIVE_UP_AFTER
    end

    # A page shows only UTF-8 without null characters. A text that takes too long to search is not kept at all,
    # since a credential can be in it.
    def clean(text, kept_out, filtered = FILTERED)
      text.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(kept_out, filtered)
    rescue Regexp::TimeoutError
      UNSEARCHED
    end

    # As they are, and as JSON and a URL write them.
    def secrets_in_each_form
      long_enough = secrets.compact_blank.reject { |secret| secret.size < SHORT }
      forms = long_enough.flat_map do |secret|
        [ secret, JSON.generate(secret)[1..-2], ERB::Util.url_encode(secret) ]
      end
      longest_first = forms.uniq.sort_by { |form| -form.size }

      Regexp.union(longest_first.map { |form| with_any_slash(form) })
    end

    def with_any_slash(text)
      parts = text.split("/", -1).map { |part| Regexp.escape(part) }
      Regexp.new(parts.join(PLAIN_OR_ESCAPED_SLASH.to_s))
    end
end
