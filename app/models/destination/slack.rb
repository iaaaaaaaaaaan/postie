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

    response.is_a?(Net::HTTPOK) ? Delivered.new : reject("Slack answered #{response.code} #{response.body}")
  rescue Timeout::Error
    reject "Slack did not answer in time."
  rescue => error
    reject "The request to Slack failed. #{error.message}"
  end

  private
    # PostgreSQL stores only UTF-8 without null characters.
    def reject(reason)
      reason = reason.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(URI(webhook_url).path, "[FILTERED]")

      Rejected.new(reason.squish.truncate(300))
    end
end
