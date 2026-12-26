# A bot of Telegram, which posts to one chat. A 429 says in its body how long to wait.
# https://core.telegram.org/bots/api#sendmessage
class Destination::Telegram < Destination
  include OverHttp

  API = "https://api.telegram.org"

  setup :bot_token, as: :password, label: "Bot token", secret: true, placeholder: "123456789:AA…",
    hint: "BotFather gives it when you make the bot. Anyone who has the token can post as the bot."
  setup :chat_id, as: :text, label: "Chat ID",
    hint: "A number such as -1001234567890, or the @name of a public channel. Add the bot to the chat first."

  validates :bot_token, format: { with: /\A\d+:[\w-]{30,}\z/, message: "must be digits, a colon, and then letters and digits" }
  validates :chat_id, format: { with: /\A(?:-?\d{1,20}|@[a-z]\w{3,31})\z/i, message: "must be a number, or the @name of a public channel" }

  def self.title = "Telegram"
  def self.who = "Telegram"
  def self.ids? = false
  def self.handle = Handle::Kind.new("Telegram user ID", "531027746", /\A\d{5,15}\z/, "is digits")

  # One message a second in a chat with a person, whose ID is a plain number, and 20 a minute in a group:
  # https://core.telegram.org/bots/faq#my-bot-is-hitting-limits-how-do-i-avoid-this
  def rate = chat_id.match?(/\A\d/) ? 1 : 20.0 / 60

  private
    def request_for(message)
      Request.new("POST", uri_of("#{API}/bot#{bot_token}/sendMessage"), { "content-type" => "application/json", "user-agent" => "postie/1.0" }, { **message.payload, chat_id: }.to_json)
    end

    def wait_for(response, body)
      super || seconds(value_in(body, "parameters", "retry_after").to_s)
    end

    def secrets
      [ bot_token ]
    end

    def meaning(code, body)
      moved_to = value_in(body, "parameters", "migrate_to_chat_id")

      case code
      when 400
        if moved_to then "The group became a supergroup. Its chat ID is #{moved_to} now, so save that one here."
        elsif value_in(body, "description").to_s.include?("chat not found") then "The bot cannot find this chat. Check the chat ID, and add the bot to the chat."
        else super
        end
      when 401, 404 then "It does not know this bot token. Paste the token that BotFather gives."
      when 403 then "The bot cannot post in this chat. Add it to the chat again, and let it send messages."
      else super
      end
    end

    def fault(code, body)
      case code
      when 400 then value_in(body, "parameters", "migrate_to_chat_id") || value_in(body, "description").to_s.include?("chat not found") ? :setup : :message
      when 403 then :setup
      when 404 then :credential
      else super
      end
    end
end
