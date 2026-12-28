# An incoming webhook of Slack, which posts to the one channel it was made for.
class Destination::Slack < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://hooks\.slack\.com/[\w/-]+},
    hint: "In Slack, make an app, add an incoming webhook to a channel and copy its URL.",
    guide: "https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks",
    message: "must start with https://hooks.slack.com/"

  COPY_AGAIN = "Open your app at api.slack.com/apps. " \
    "Under Incoming Webhooks, copy the URL again or add a new webhook. Then edit this destination and paste the URL."
  OTHER_CHANNEL = "add a webhook for another channel at api.slack.com/apps and paste its URL into this destination."
  NOTHING_THERE = [ "Nothing is at this URL. Someone removed the webhook, or a part of the URL is wrong.", COPY_AGAIN ]
  NO_CHANNEL = [ "The channel of this webhook does not exist any more.", OTHER_CHANNEL.upcase_first ]

  # Slack answers with one word. These are about the webhook, its channel or its workspace, and here is what each means
  # and what a person does then: https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks#handling_errors
  REPAIRS = {
    "no_service" => NOTHING_THERE,
    "no_service_id" => NOTHING_THERE,
    "no_active_hooks" => NOTHING_THERE,
    "no_team" => NOTHING_THERE,
    "invalid_token" => [ "The last part of this URL is wrong or does not work any more.", COPY_AGAIN ],
    "channel_is_archived" =>
      [ "The channel of this webhook is archived.", "Unarchive the channel in Slack, or #{OTHER_CHANNEL}" ],
    "channel_not_found" => NO_CHANNEL,
    "user_not_found" => NO_CHANNEL,
    "posting_to_general_channel_denied" => [
      "The person who made this webhook is not allowed to post in this channel.",
      "Ask an admin of your Slack workspace, or #{OTHER_CHANNEL}"
    ],
    "action_prohibited" =>
      [ "An admin of your Slack workspace does not allow this webhook to post.", "Ask the admin to allow it." ],
    "team_disabled" =>
      [ "This Slack workspace is not active any more.", "Use a webhook from another workspace." ]
  }

  MENTIONS = Destination::Mentions.new(
    calls: {
      "here" => "Notifies everyone active in the channel",
      "channel" => "Notifies everyone in the channel"
    },
    whose: "A person or a group",
    id: "Slack ID",
    format: /\A[UWS][A-Z0-9]{8,}\z/,
    rule: "It starts with U, W or S, like U04MINAPRK.",
    where: "In Slack, open their profile and select More, then Copy member ID. " \
      "For a group, open Slack in a browser: the address of the group ends with its ID."
  )

  def self.title
    "Slack"
  end

  def self.who
    "Slack"
  end

  def self.mentions
    MENTIONS
  end

  # "1 per second" for an incoming webhook: https://docs.slack.dev/apis/web-api/rate-limits
  def rate
    1
  end

  def says_repair?(answer)
    repair(answer.response_code, answer.response_body).present?
  end

  # A wrong token is a credential. Whatever else Slack says of the webhook is a fault of the destination.
  def meaning(code, body)
    words_and_repair = repair(code, body)

    if words_and_repair
      Meaning.new(body == "invalid_token" ? :credential : :setup, *words_and_repair)
    else
      super
    end
  end

  private
    def repair(code, body)
      REPAIRS[body] || ([ "This URL is not complete.", COPY_AGAIN ] if code == 302)
    end
end
