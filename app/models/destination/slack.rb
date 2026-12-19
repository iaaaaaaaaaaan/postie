# An incoming webhook of Slack, which posts to the one channel it was made for.
#
# Slack takes about one message a second for each channel, and lets short bursts go over it.
# https://docs.slack.dev/apis/web-api/rate-limits
class Destination::Slack < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://hooks\.slack\.com/[\w/-]+},
    hint: "In Slack, add an incoming webhook to a channel and copy its URL.",
    message: "must start with https://hooks.slack.com/"

  def self.title = "Slack"
  def self.who = "Slack"
  def self.handle = Handle::Kind.new("Slack member ID", "U024BE7LH", /\A[UW][A-Z0-9]{2,}\z/, "starts with U or W, like U024BE7LH")

  private
    def accepts?(response, _)
      response.is_a?(Net::HTTPOK)
    end
end
