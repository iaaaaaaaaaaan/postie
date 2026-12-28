# A webhook of Discord, which posts to the one channel it was made for.
# https://docs.discord.com/developers/resources/webhook#execute-webhook
#
# Discord counts the requests of each webhook, and tells its limit only in its answers: a 429 says how long to wait.
# https://docs.discord.com/developers/topics/rate-limits
class Destination::Discord < Destination
  include IncomingWebhook

  HOST = %r{https://(?:(?:canary|ptb)\.)?discord(?:app)?\.com}

  takes_webhook_url %r{#{HOST}/api/(?:v\d+/)?webhooks/\d+/[\w-]+(?:\?thread_id=\d+)?},
    placeholder: "https://discord.com/api/webhooks/…",
    hint: "In Discord, open a channel's Integrations, make a webhook and copy its URL.",
    guide: "https://support.discord.com/hc/en-us/articles/228383668-Intro-to-Webhooks",
    message: "must start with https://discord.com/api/webhooks/"

  # https://docs.discord.com/developers/topics/opcodes-and-status-codes
  UNKNOWN_WEBHOOK = 10015
  NEEDS_THREAD = 220001

  MENTIONS = Destination::Mentions.new(
    calls: {},
    whose: "A person",
    id: "Discord user ID",
    format: /\A\d{15,20}\z/,
    rule: "It is 15 to 20 digits, like 80351110224678912.",
    where: "In Discord, turn on Developer Mode in your settings. Then right-click their name and select Copy User ID."
  )

  def self.title
    "Discord"
  end

  def self.who
    "Discord"
  end

  def self.mentions
    MENTIONS
  end

  private
    # Without wait, Discord answers before it keeps the message, and says nothing when it does not.
    def uri
      super.tap { |uri| uri.query = [ uri.query, "wait=true" ].compact.join("&") }
    end

    # The body counts in seconds. Retry-After counts in milliseconds when the URL names no version of the API, and the
    # URL that Discord gives out names none. Cloudflare, in front of Discord, answers with a text and a Retry-After in
    # seconds.
    def wait_for(response, body)
      return super if response.main_type == "text"

      wait = value_in(body, "retry_after")
      seconds(wait.ceil.to_s) if wait.is_a?(Numeric) && wait.finite?
    end

    def meaning(code, body)
      case value_in(body, "code")
      when UNKNOWN_WEBHOOK
        "Someone deleted this webhook or its channel. Make a new webhook."
      when NEEDS_THREAD
        "This webhook posts to a forum. Add ?thread_id= and the ID of one of its posts to the URL."
      else
        super
      end
    end

    def fault(code, body)
      value_in(body, "code") == NEEDS_THREAD ? :setup : super
    end

    # One value of an answer, or nil when that is no JSON, or JSON of another shape.
    def value_in(body, name)
      answer = JSON.parse(body.to_s)
      answer[name] if answer.is_a?(Hash)
    rescue JSON::ParserError, EncodingError
      nil
    end
end
