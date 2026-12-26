# An incoming webhook of Slack, which posts to the one channel it was made for.
class Destination::Slack < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://hooks\.slack\.com/[\w/-]+},
    hint: "In Slack, make an app, add an incoming webhook to a channel and copy its URL.",
    guide: "https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks",
    message: "must start with https://hooks.slack.com/"

  COPY_AGAIN = "Open your app at api.slack.com/apps. Under Incoming Webhooks, copy the URL again or add a new webhook. Then paste the URL here."
  OTHER_CHANNEL = "add a webhook for another channel at api.slack.com/apps and paste its URL here."

  def self.title = "Slack"
  def self.who = "Slack"
  def self.handle = Handle::Kind.new("Slack member ID", "U024BE7LH", /\A[UW][A-Z0-9]{2,}\z/, "starts with U or W, like U024BE7LH")

  # "1 per second" for an incoming webhook: https://docs.slack.dev/apis/web-api/rate-limits
  def rate = 1

  private
    def accepts?(response, _)
      response.is_a?(Net::HTTPOK)
    end

    # Slack answers with one word, such as no_service:
    # https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks#handling_errors
    def meaning(code, body)
      case body
      when "no_service", "no_service_id", "no_active_hooks", "no_team" then "Nothing is at this URL. Someone removed the webhook, or a part of the URL is wrong. #{COPY_AGAIN}"
      when "invalid_token" then "The last part of this URL is wrong or does not work any more. #{COPY_AGAIN}"
      when "channel_is_archived" then "The channel of this webhook is archived. Unarchive the channel in Slack, or #{OTHER_CHANNEL}"
      when "channel_not_found", "user_not_found" then "The channel of this webhook does not exist any more. #{OTHER_CHANNEL.upcase_first}"
      when "posting_to_general_channel_denied" then "The person who made this webhook is not allowed to post in this channel. Ask an admin of your Slack workspace, or #{OTHER_CHANNEL}"
      when "action_prohibited" then "An admin of your Slack workspace does not allow this webhook to post. Ask the admin to allow it."
      when "team_disabled" then "This Slack workspace is not active any more. Use a webhook from another workspace."
      else code == 302 ? "This URL is not complete. #{COPY_AGAIN}" : super
      end
    end

    def fault(code, body)
      case body
      when "channel_not_found", "user_not_found", "posting_to_general_channel_denied", "action_prohibited", "team_disabled" then :setup
      else super
      end
    end
end
