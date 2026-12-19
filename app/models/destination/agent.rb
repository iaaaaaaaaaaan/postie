# An AI agent. It signs in at /mcp with its token and subscribes by itself, so it has no address here: each Subscription
# brings its own. What goes there, and how, is the webhook delivery of MCP Events:
# https://github.com/modelcontextprotocol/ext-events/blob/main/specification/beta/events/events.mdx#webhook-based-delivery
class Destination::Agent < Destination
  include OverHttp, Signing

  LOGIN = /[\w.-]+(\[bot\])?/
  MAX_BODY = 256.kilobytes
  MAX_SUBSCRIPTIONS = 100
  DECLINED = %w[ 410 413 ] # The agent does not want this event, or it is too large. Any other error can pass.

  # The agent did not get a message of the protocol.
  class Unheard < StandardError; end

  setup :acts_as, as: :text, label: "Acts as", placeholder: "release-bot", optional: true,
    hint: "The login that the agent uses at your senders: a GitHub login, a Trello username or an Asana user ID, with commas between several. An event that it caused never goes back to it."

  before_validation { self.acts_as = acts_as.to_s.strip }
  validates :acts_as, allow_blank: true, length: { maximum: 500 },
    format: { with: /\A#{LOGIN}(\s*,\s*#{LOGIN})*\z/, message: "must be logins with commas between them. A login has letters, digits, dots, dashes and underscores, like release-bot" }

  has_many :subscriptions, through: :connections

  before_create :make_access_token

  # Only right after it was made. postie keeps a digest of it.
  attr_reader :new_access_token

  def self.title = "AI agent"
  def self.who = "the agent"
  def self.taken = "accepted"
  def self.subscribes? = true

  def self.signed_in_with(token)
    find_by(access_token_digest: digest(token))
  end

  def self.digest(token)
    Digest::SHA256.hexdigest(token)
  end

  # Development and test also take an agent on this machine.
  def self.stand_in?(url)
    IncomingWebhook::STAND_IN.present? && url.to_s.match?(/\A(?:#{IncomingWebhook::STAND_IN})\z/)
  end

  # One event at a time, oldest first, so that no two take the last place of an hour.
  def line? = true

  def replace_access_token
    make_access_token
    save!
  end

  # The login of the agent, when it alone caused the event and the sender says so.
  def own_name_in(event)
    own = acts_as.to_s.downcase.split(/\s*,\s*/)
    actors = event.actors if own.any?

    actors&.first if actors.present? && actors.all? { own.include?(it.downcase) }
  end

  # The subscription that this agent has for the source at the URL, or a new one that is not saved yet.
  def subscription_to(source, url)
    uid = Subscription.uid_of(self, source, url)

    subscriptions.find_by(uid:) ||
      Connection.new(source:, destination: self, transform: Transform.starter(kind)).build_subscription(uid:, url:)
  end

  # Makes the subscription, or renews the one that is there.
  def subscribe(source, url:, secret:, ends_at:)
    with_lock(LOCK) { subscription_to(source, url).tap { it.renew(secret:, ends_at:) } }
  end

  # Whether the agent showed before that it wants events at this URL.
  def verified?(url)
    subscriptions.where.not(id: Subscription.closed).any? { it.url == url }
  end

  # Asks whoever is at the URL to send a nonce back, so that nobody can point postie at someone else. Returns why it
  # failed, in a word of the protocol, or nil.
  def verify(subscription)
    challenge = SecureRandom.urlsafe_base64(32)
    response, body = send_out(control(subscription, "verification", SecureRandom.hex, challenge:))

    case response
    when Net::HTTPSuccess then "challenge_failed" unless ActiveSupport::SecurityUtils.secure_compare(value_in(body, "challenge").to_s, challenge)
    when Net::HTTPClientError then "http_4xx"
    when Net::HTTPServerError then "http_5xx"
    else "challenge_failed"
    end
  rescue Timeout::Error then "timeout"
  rescue OpenSSL::SSL::SSLError then "tls_error"
  rescue PublicAddress::Missing then raise
  rescue SystemCallError, SocketError, IOError, Net::ProtocolError, Net::HTTPBadResponse then "connection_refused"
  end

  # Tells the agent that a person ended its subscription.
  def say_refused(subscription)
    response, = send_out(control(subscription, "terminated", "#{subscription.id} #{subscription.decided_at.to_i}", error: Mcp::Error.forbidden.to_h))
    raise Unheard, "It answered #{response.code}." unless response.is_a?(Net::HTTPSuccess) || DECLINED.include?(response.code)
  rescue Timeout::Error, SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError => error
    raise Unheard, error.message
  end

  private
    def make_access_token
      @new_access_token = "pmcp_#{SecureRandom.base58(40)}"
      self.access_token_digest = self.class.digest(@new_access_token)
    end

    def request_for(message)
      data = message.payload["data"]
      raise Destination::Unsendable, "The data is an object of names and values." unless data.is_a?(Hash)

      body = JSON.generate(
        eventId: message.test ? message.id : "postie-event-#{message.event.id}",
        name: Subscription::EVENT, timestamp: message.event.received_at, data:, cursor: nil
      )
      raise Destination::Unsendable, "The event is larger than #{MAX_BODY / 1.kilobyte} KB, the most that an agent takes. Send less of it." if body.bytesize > MAX_BODY

      signed(message.subscription, message_id(message.id), body)
    end

    # A message of the protocol, which has a type where an event has its data.
    def control(subscription, type, seed, **body)
      signed(subscription, message_id(seed, type), JSON.generate({ type:, **body }))
    end

    def signed(subscription, id, body)
      uri = uri_of(subscription.url)
      headers = {
        "content-type" => "application/json", "user-agent" => "postie/1.0", "x-mcp-subscription-id" => subscription.uid,
        **signature_headers(id, body, *subscription.secrets)
      }

      Request.new("POST", uri, headers, body, [ *subscription.secrets, *uri.query.to_s.split("&").map { it.split("=", 2).last } ])
    end

    # The same on every try, and nobody can guess it.
    def message_id(seed, type = nil)
      key = Rails.application.key_generator.generate_key("the id of a message to an agent")

      [ "msg", type, OpenSSL::HMAC.hexdigest("SHA256", key, seed) ].compact.join("_")
    end

    def address_of(uri)
      PublicAddress.of(uri.hostname, uri.port) unless self.class.stand_in?(uri)
    end

    def refuses?(response)
      DECLINED.include?(response&.code)
    end

    def meaning(code, body)
      case code
      when 300..399 then "It points to another URL, and postie follows no redirect. The agent has to subscribe with the URL that it points to."
      when 401, 403 then "It did not take the signature of postie. The agent can subscribe again with a new secret."
      when 410 then "It turned this event away on purpose, so postie does not try it again."
      when 413 then "The event is too large for it, so postie does not try it again."
      else super
      end
    end

    def secrets = []
end
