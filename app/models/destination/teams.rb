# A workflow of Microsoft Teams that starts with a webhook request and posts the card it gets. The URL can have any
# host, and the workflow says nothing of what came after, so a good answer means only that Teams took the message.
# https://learn.microsoft.com/microsoftteams/platform/webhooks-and-connectors/how-to/add-incoming-webhook
#
# Teams takes about 28 KB a message. https://learn.microsoft.com/connectors/teams/#known-issues-and-limitations-with-actions
class Destination::Teams < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://[^\s/?#@]+/[^\s#]+}, placeholder: "https://…/workflows/…",
    hint: "In Teams, make a workflow that posts to a channel when a webhook request comes in, and copy its URL.",
    guide: "https://support.microsoft.com/workflows/send-messages-in-teams-using-incoming-webhooks",
    message: "must be the https:// URL that the workflow shows"

  def self.title = "Microsoft Teams"
  def self.who = "Teams"
  def self.taken = "accepted"

  # A workflow may post 25 cards in 300 seconds. It answers before it posts, so nobody would hear of those over that.
  # https://learn.microsoft.com/connectors/teams/#throttling-limits
  def rate = 25.0 / 300

  private
    def meaning(code, body)
      case code
      when 200..299 then "The workflow posts it from here. Teams does not tell postie when that fails."
      when 401, 403 then "The workflow does not let postie in. Copy its URL again, whole, and let anyone trigger it."
      when 404 then "No workflow is at this URL. Someone deleted it, or it has a new URL."
      else super
      end
    end
end
