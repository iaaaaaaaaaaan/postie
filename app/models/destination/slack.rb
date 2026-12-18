class Destination::Slack < Destination
  include OverHttp

  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}

  setup :webhook_url, as: :url, label: "Webhook URL", secret: true,
    hint: "In Slack, add an incoming webhook to a channel and copy its URL. Anyone who has the URL can post to the channel."

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.title = "Slack"
  def self.who = "Slack"

  private
    def request_for(message)
      Request.new("POST", URI(webhook_url), { "content-type" => "application/json" }, message.payload.to_json)
    end

    def accepts?(response)
      response.is_a?(Net::HTTPOK)
    end

    def secrets
      [ URI(webhook_url).path ]
    end
end
