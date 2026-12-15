require "net/http"

class Destination::Slack < Destination
  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}
  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }
  PLAIN_OR_ESCAPED_SLASH = %r{\\*/|%2F}i

  store_accessor :config, :webhook_url

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.model_name = Destination.model_name

  def deliver(payload)
    request_body = payload.to_json
    uri = URI(webhook_url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) do |http|
      http.post(uri.path, request_body, "content-type" => "application/json")
    end

    exchange = answered(request_body, response)
    case response
    when Net::HTTPOK then Delivered.new(exchange)
    when Net::HTTPTooManyRequests then Retry.new(exchange, retry_after(response["retry-after"]))
    when Net::HTTPServerError then Retry.new(exchange, nil)
    else Rejected.new(exchange)
    end
  rescue Timeout::Error
    Retry.new(unanswered(request_body, "Slack did not answer in time."), nil)
  rescue SystemCallError, SocketError, IOError => error
    Retry.new(unanswered(request_body, "The request to Slack failed. #{error.message}"), nil)
  rescue => error
    Rejected.new(unanswered(request_body, "The request to Slack failed. #{error.message}"))
  end

  private
    def answered(request_body, response)
      Exchange.new(request_body: clean(request_body), response_code: response.code.to_i, response_body: clean(response.body.to_s), error: nil)
    end

    def unanswered(request_body, error)
      Exchange.new(request_body: clean(request_body), response_code: nil, response_body: nil, error: clean(error).squish.truncate(300))
    end

    def retry_after(header)
      [ header.to_i, 1 ].max.seconds if header&.match?(/\A\d+\z/)
    end

    # PostgreSQL stores only UTF-8 without null characters.
    def clean(text)
      text.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(/#{URI(webhook_url).path.gsub("/") { PLAIN_OR_ESCAPED_SLASH }}/, "[FILTERED]")
    end
end
