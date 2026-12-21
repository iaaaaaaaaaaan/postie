# An incoming webhook of Google Chat, which posts to the one space it was made for.
# https://developers.google.com/workspace/chat/quickstart/webhooks
#
# It takes 32,000 bytes a message. https://developers.google.com/workspace/chat/create-messages
class Destination::GoogleChat < Destination
  include IncomingWebhook

  takes_webhook_url %r{https://chat\.googleapis\.com/v1/spaces/[\w-]+/messages\?(?=\S*key=)(?=\S*token=)[\w%.~=&-]+},
    placeholder: "https://chat.googleapis.com/v1/spaces/…",
    hint: "In Google Chat, open Apps & integrations of a space, add a webhook and copy its URL.",
    message: "must start with https://chat.googleapis.com/v1/spaces/ and have a key and a token"

  def self.title = "Google Chat"
  def self.who = "Google Chat"
  def self.threads? = true
  def self.handle = Handle::Kind.new("Google Chat user ID", "107394625510", /\A\d{6,30}\z/, "is digits")

  # "1 request per second, shared among all webhooks in the space":
  # https://developers.google.com/workspace/chat/quickstart/webhooks#limitations_and_considerations
  def rate = 1

  private
    # The first message with a key starts its thread, and the next ones reply there.
    def uri_for(message)
      message.conversation ? uri_with(messageReplyOption: "REPLY_MESSAGE_FALLBACK_TO_NEW_THREAD") : super
    end

    def body_for(message)
      message.conversation ? { **message.payload, thread: { threadKey: message.conversation.key } } : super
    end

    def root_in(body)
      value_in(body, "thread", "name")
    end

    def meaning(code, body)
      case code
      when 400 then "It does not take this message, or the URL has lost its key."
      when 403, 404 then "No space has this webhook. Someone removed the webhook or the space."
      else super
      end
    end

    def fault(code, body)
      code == 403 ? :setup : super
    end
end
