require "net/http"

class Destination::Slack < Destination
  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}
  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }

  store_accessor :config, :webhook_url

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.model_name = Destination.model_name

  def deliver(payload)
    uri = URI(webhook_url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) do |http|
      http.post(uri.path, payload.to_json, "content-type" => "application/json")
    end

    case response
    when Net::HTTPOK then Delivered.new
    when Net::HTTPTooManyRequests then Retry.new(answer(response), retry_after(response["retry-after"]))
    when Net::HTTPServerError then Retry.new(answer(response), nil)
    else Rejected.new(answer(response))
    end
  rescue Timeout::Error
    Retry.new("Slack did not answer in time.", nil)
  rescue SystemCallError, SocketError, IOError => error
    Retry.new(clean("The request to Slack failed. #{error.message}"), nil)
  rescue => error
    Rejected.new(clean("The request to Slack failed. #{error.message}"))
  end

  private
    def answer(response)
      clean "Slack answered #{response.code} #{response.body}"
    end

    def retry_after(header)
      [ header.to_i, 1 ].max.seconds if header&.match?(/\A\d+\z/)
    end

    # PostgreSQL stores only UTF-8 without null characters.
    def clean(reason)
      reason.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(URI(webhook_url).path, "[FILTERED]").squish.truncate(300)
    end
end
