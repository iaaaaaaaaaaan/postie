# An incoming webhook of a Mattermost server, which posts to the channel it was made for.
# https://developers.mattermost.com/integrate/webhooks/incoming/
#
# Each server sets its own limit, which is off unless someone turned it on.
# https://docs.mattermost.com/administration-guide/configure/rate-limiting-configuration-settings.html
class Destination::Mattermost < Destination
  include IncomingWebhook

  takes_webhook_url %r{https?://[^\s/?#@]+(?:/[\w.~-]+)*/hooks/\w+}, placeholder: "https://mattermost.example.com/hooks/…",
    hint: "In Mattermost, open Integrations, add an incoming webhook and copy its URL.",
    message: "must be a URL of your server with /hooks/ and a key"

  def self.title = "Mattermost"
  def self.who = "Mattermost"

  # @channel reaches everyone, and Mattermost also reads it in @channel. with a dot, a dash or an underscore at its end.
  def self.handle
    Handle::Kind.new("Mattermost username", "mina", /\A(?!(?:all|channel|here)[._-]*\z)[a-z0-9][a-z0-9._-]{0,63}\z/, "is lowercase letters, digits, dots, dashes and underscores, and not all, channel or here")
  end

  private
    def meaning(code, body)
      case code
      when 400, 404 then "It does not take this message, or someone deleted this webhook."
      when 403 then "This webhook may not post in its channel."
      when 501 then "Incoming webhooks are off on this server."
      else super
      end
    end

    def fault(code, body)
      code == 403 ? :setup : super
    end
end
