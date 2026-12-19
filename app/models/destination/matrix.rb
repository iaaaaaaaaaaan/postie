# One room of a Matrix homeserver, where postie posts as the user of an access token.
# https://spec.matrix.org/latest/client-server-api/#sending-events-to-a-room
#
# Each homeserver sets its own limit, and a 429 says in Retry-After how long to wait.
# https://spec.matrix.org/latest/client-server-api/#rate-limiting
class Destination::Matrix < Destination
  include OverHttp

  EVENT_ID = /\A\$[^\s\0]{1,254}\z/

  setup :homeserver, as: :url, label: "Homeserver URL", placeholder: "https://matrix.example.org",
    hint: "Use http:// only inside your own network, where nobody can read the access token on its way."
  setup :room_id, as: :text, label: "Room ID",
    hint: "Like !abcdef:example.org, in the advanced settings of the room. Invite postie's user to the room first."
  setup :access_token, as: :password, label: "Access token", secret: true,
    hint: "The token of the user that postie posts as. Make a user of its own for postie."

  validates :homeserver, web_url: true
  validates :room_id, format: { with: /\A![^\s\0]{1,254}\z/, message: "must start with !, like !abcdef:example.org" }
  validates :access_token, format: { with: /\A[\x21-\x7e]+\z/, message: "must be one line without spaces" }

  def self.title = "Matrix"
  def self.who = "the homeserver"
  def self.threads? = true
  def self.handle = Handle::Kind.new("Matrix user ID", "@mina:example.org", /\A@[^:\s]+:[^\s]+\z/, "looks like @mina:example.org")

  private
    # The id of the message is the transaction ID, so the homeserver takes a retry for the message that it has.
    def request_for(message)
      path = [ "rooms", room_id, "send", "m.room.message", message.id ].map { ERB::Util.url_encode(it) }.join("/")
      headers = { "content-type" => "application/json", "user-agent" => "postie/1.0", "authorization" => "Bearer #{access_token}" }

      Request.new("PUT", uri_of("#{homeserver.chomp("/")}/_matrix/client/v3/#{path}"), headers, { **message.payload, **in_thread(message.conversation&.root) }.to_json)
    end

    # https://spec.matrix.org/latest/client-server-api/#threading
    def in_thread(event_id)
      return {} unless event_id

      { "m.relates_to" => { rel_type: "m.thread", event_id:, is_falling_back: true, "m.in_reply_to" => { event_id: } } }
    end

    def root_in(body)
      value_in(body, "event_id").then { it if it.is_a?(String) && it.match?(EVENT_ID) }
    end

    def secrets
      [ access_token ]
    end

    def meaning(code, body)
      case code
      when 401 then "It does not know this access token. The user may have signed out, so paste a new one."
      when 403 then "postie's user is not in this room, or may not post there. Invite it, and accept the invitation as that user."
      else super
      end
    end

    def fault(code, body)
      code == 403 ? :setup : super
    end
end
