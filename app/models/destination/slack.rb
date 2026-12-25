# An incoming webhook of Slack, which posts to the one channel it was made for.
class Destination::Slack < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://hooks\.slack\.com/[\w/-]+},
    hint: "In Slack, make an app, add an incoming webhook to a channel and copy its URL.",
    guide: "https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks",
    message: "must start with https://hooks.slack.com/"

  def self.title = "Slack"
  def self.who = "Slack"
  def self.handle = Handle::Kind.new("Slack member ID", "U024BE7LH", /\A[UW][A-Z0-9]{2,}\z/, "starts with U or W, like U024BE7LH")

  # "1 per second" for an incoming webhook: https://docs.slack.dev/apis/web-api/rate-limits
  def rate = 1

  private
    def accepts?(response, _)
      response.is_a?(Net::HTTPOK)
    end
end
