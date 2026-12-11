class Destination::Slack < Destination
  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}

  store_accessor :config, :webhook_url

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.model_name = Destination.model_name
end
