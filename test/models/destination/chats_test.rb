require "test_helper"
require "test_helpers/endpoint_test_helper"

# The kinds that post a message to a chat: their setup, their request, and their answers in words.
class Destination::ChatsTest < ActiveSupport::TestCase
  include EndpointTestHelper

  TOKEN = "123456789:AAsecretsecretsecretsecretsecretsecret"
  SETUPS = {
    "Slack" => { webhook_url: "https://hooks.slack.com/services/T000/B000/secret" },
    "Discord" => { webhook_url: "https://discord.com/api/webhooks/1234/secret-Key_1" },
    "Teams" => { webhook_url: "https://prod-12.example.com:443/workflows/secret/triggers/manual/paths/invoke?api-version=1&sig=secretsig" },
    "GoogleChat" => { webhook_url: "https://chat.googleapis.com/v1/spaces/AAAA/messages?key=secretkey&token=secrettoken%3D" },
    "Telegram" => { bot_token: TOKEN, chat_id: "-1001234567890" },
    "Matrix" => { homeserver: "https://matrix.example.org", room_id: "!abc:example.org", access_token: "secret_token" },
    "Mattermost" => { webhook_url: "https://chat.example.com/team/hooks/secretkey1" }
  }

  # ---------- setup ----------

  {
    "Slack" => [ { webhook_url: "https://hooks.slack.com/workflows/a-b_c/1" }, { webhook_url: "http://127.0.0.1:3901/status/404" } ],
    "Discord" => [ { webhook_url: "https://canary.discord.com/api/v10/webhooks/1/a" }, { webhook_url: "https://discordapp.com/api/webhooks/1/a?thread_id=2" } ],
    "Teams" => [ { webhook_url: "https://example.environment.api.powerplatform.com/powerautomate/a?sig=b" } ],
    "Telegram" => [ { chat_id: "42" }, { chat_id: "@deploys" } ],
    "Matrix" => [ { homeserver: "http://matrix.internal:8008/" }, { room_id: "!opaque-id_without-a-server" } ],
    "Mattermost" => [ { webhook_url: "http://10.0.0.5:8065/hooks/abc" } ]
  }.each do |kind, setups|
    test "#{kind} accepts each form of its setup" do
      [ {}, *setups ].each { |setup| assert build(kind, **setup).valid?, setup.inspect }
    end
  end

  {
    "Slack" => [ [ nil, "", "https://hooks.slack.com/", "http://hooks.slack.com/services/a", "https://hooks.slack.com.example.com/services/a", "https://hooks.slack.com@example.com/a", "https://hooks.slack.com/@example.com", "https://hooks.slack.com/a?b", "https://hooks.slack.com/a#b", " https://hooks.slack.com/a", "https://hooks.slack.com/a\n", "http://example.com/\nhttps://hooks.slack.com/a", "https://hooks.slack.com/é", "http://127.0.0.1/a", "http://127.0.0.1:80@example.com/a", "http://127.0.0.1:a/", "http://localhost:3901/a" ].map { { webhook_url: it } }, "Webhook URL must start with https://hooks.slack.com/" ],
    "Discord" => [ [ { webhook_url: "" }, { webhook_url: "http://discord.com/api/webhooks/1/a" }, { webhook_url: "https://discord.com.example.com/api/webhooks/1/a" }, { webhook_url: "https://discord.com@example.com/api/webhooks/1/a" }, { webhook_url: "https://discord.com/api/webhooks/1/a?wait=false" }, { webhook_url: "https://discord.com/api/webhooks/1/a\nb" } ], "Webhook URL must start with https://discord.com/api/webhooks/" ],
    "Teams" => [ [ { webhook_url: "" }, { webhook_url: "http://example.com/a" }, { webhook_url: "https://example.com" }, { webhook_url: "https://user@example.com/a" }, { webhook_url: "https://example.com/a b" } ], "Webhook URL must be the https:// URL that the workflow shows" ],
    "GoogleChat" => [ [ { webhook_url: "" }, { webhook_url: "https://chat.googleapis.com/v1/spaces/a/messages" }, { webhook_url: "https://chat.googleapis.com/v1/spaces/a/messages?key=a" }, { webhook_url: "https://example.com/v1/spaces/a/messages?key=a&token=b" } ], "Webhook URL must start with https://chat.googleapis.com/v1/spaces/ and have a key and a token" ],
    "Mattermost" => [ [ { webhook_url: "" }, { webhook_url: "https://chat.example.com/a" }, { webhook_url: "https://chat.example.com/hooks/a?b=c" }, { webhook_url: "ftp://chat.example.com/hooks/a" } ], "Webhook URL must be a URL of your server with /hooks/ and a key" ],
    "Telegram" => [ [ { chat_id: "" }, { chat_id: "deploys" }, { chat_id: "@a b" } ], "Chat ID must be a number, or the @name of a public channel" ],
    "Matrix" => [ [ { room_id: "" }, { room_id: "#general:example.org" }, { room_id: "!a b" } ], "Room ID must start with !, like !abcdef:example.org" ]
  }.each do |kind, (setups, message)|
    test "#{kind} refuses what it cannot post to" do
      setups.each do |setup|
        destination = build(kind, **setup)

        assert destination.invalid?, setup.inspect
        assert_equal [ message ], destination.errors.full_messages
      end
    end
  end

  UNREADABLE = "is not a URL that a request can use. Encode a character like | as %7C, and write a host like bücher.example with its xn-- name"

  test "a URL that no request can use is refused in words" do
    {
      "Teams" => [ "https://teams.example.com/workflows/a|b?sig=c", "https://teams.example.com/a?sig=%zz", "https://teams.example.com:abc/a" ],
      "Mattermost" => [ "https://chat.bücher.example/hooks/abc", "https://chat.bücher.example:8065/a/hooks/abc" ]
    }.each do |kind, urls|
      urls.each do |webhook_url|
        destination = build(kind, webhook_url:)

        assert destination.invalid?, webhook_url
        assert_equal [ "Webhook URL #{UNREADABLE}" ], destination.errors.full_messages
      end
    end
    [ "https://matrix.bücher.example", "mailto:ops" ].each { |homeserver| assert_equal [ "Homeserver URL #{UNREADABLE}" ], build("Matrix", homeserver:).tap(&:validate).errors.full_messages }
    assert build("Mattermost", webhook_url: "https://chat.xn--bcher-kva.example/hooks/abc").valid?
  end

  test "a URL that is saved and cannot be read makes no request, and the error does not have it" do
    SETUPS.each do |kind, setup|
      setup = setup.to_h { |name, value| [ name, name.in?(%i[ webhook_url homeserver bot_token ]) ? "https://example.com/secret|secret" : value ] }
      destination = Destination.const_get(kind).new(name: "deploys", **setup)

      [ -> { destination.deliver(hello) }, -> { destination.preview(hello) } ].each do |use|
        error = assert_raises(Destination::Unsendable, kind, &use)
        assert_equal [ "postie cannot read the URL of deploys. Edit this destination and paste the URL again.", nil ], [ error.message, error.cause ], kind
      end
    end
    assert_raises(Destination::Unsendable) { Destination::Slack.new(name: "deploys").deliver(hello) }
  end

  test "a token and a homeserver that cannot work are refused" do
    {
      build("Telegram", bot_token: "123:short") => "Bot token must be digits, a colon, and then letters and digits",
      build("Telegram", bot_token: "#{TOKEN}/../a") => "Bot token must be digits, a colon, and then letters and digits",
      build("Matrix", access_token: "a\r\nx: 1") => "Access token must be one line without spaces",
      build("Matrix", homeserver: "matrix.example.org") => "Homeserver URL must be an https:// or http:// URL with a host"
    }.each do |destination, message|
      assert destination.invalid?
      assert_equal [ message ], destination.errors.full_messages
    end
  end

  test "the database has no readable secret of any kind" do
    SETUPS.each do |kind, setup|
      destination = build(kind).tap(&:save!)

      assert_no_match(/secret/, Destination.connection.select_value("SELECT config FROM destinations WHERE id = #{destination.id}"))
      assert_equal setup, Destination.find(destination.id).then { |saved| setup.keys.index_with { saved.public_send(it) } }
    end
  end

  # ---------- the request ----------

  test "each kind makes the request that its platform takes" do
    body = JSON.generate(payload)

    {
      "Discord" => [ "POST", "/a/secretkey1?wait=true", body ],
      "Teams" => [ "POST", "/a/secretkey1", body ],
      "GoogleChat" => [ "POST", "/a/secretkey1", body ],
      "Mattermost" => [ "POST", "/a/secretkey1", body ],
      "Telegram" => [ "POST", "/bot#{TOKEN}/sendMessage", JSON.generate(**payload, chat_id: "-1001234567890") ],
      "Matrix" => [ "PUT", "/_matrix/client/v3/rooms/%21abc%3Aexample.org/send/m.room.message/postie-7", body ]
    }.each do |kind, expected|
      received, outcome = send_through(kind)

      assert_equal expected, [ received.method, received.path, received.body ], kind
      assert_equal "application/json", received.headers["content-type"]
      assert_instance_of Destination::Delivered, outcome
    end
    assert_equal "Bearer secret_token", send_through("Matrix").first.headers["authorization"]
  end

  test "Discord keeps the forum post that its URL names" do
    received, = send_through("Discord", path: "/a/secretkey1?thread_id=5")

    assert_equal "/a/secretkey1?thread_id=5&wait=true", received.path
  end

  test "nothing that postie keeps, shows or logs has a secret, even when the other side says it back" do
    SETUPS.each_key do |kind|
      token = " secret+token" if SETUPS[kind].key?(:webhook_url)
      received = outcome = nil
      log = capture_log { received, outcome = send_through(kind, path: "/a/secretkey1?key=secretkey&token=secret%2Btoken") { |request| [ 400, {}, [ "refused #{request.path} #{request.headers["authorization"]}#{token}" ] ] } }

      assert_match(/secret/, "#{received.path} #{received.headers}")
      assert_no_match(/secret/, outcome.exchange.to_h.to_json, kind)
      assert_no_match(/secret/, build(kind).preview(hello).to_json, kind)
      assert_no_match(/secret/, log, kind)
    end
  end

  test "an error on the way has no secret either" do
    { "Discord" => { webhook_url: "http://127.0.0.1:1/secretkey1" }, "Matrix" => { homeserver: "http://127.0.0.1:1" } }.each do |kind, setup|
      outcome = build(kind, **setup).deliver(hello)

      assert_instance_of Destination::Retry, outcome
      assert_match(/\AThe request to .* failed\./, outcome.exchange.error)
      assert_no_match(/secret/, outcome.exchange.to_h.to_json)
    end
  end

  # ---------- the answer ----------

  {
    "Discord" => {
      [ 404, '{"message":"Unknown Webhook","code":10015}' ] => "Discord answered 404 Not Found. Someone deleted this webhook or its channel. Make a new webhook.",
      [ 400, '{"message":"…","code":220001}' ] => "Discord answered 400 Bad Request. This webhook posts to a forum. Add ?thread_id= and the ID of one of its posts to the URL.",
      [ 400, "[1]" ] => "Discord answered 400 Bad Request. It does not take this message.",
      [ 204, "" ] => "Discord answered 204 No Content."
    },
    "Teams" => {
      [ 202, "" ] => "Teams answered 202 Accepted. The workflow posts it from here. Teams does not tell postie when that fails.",
      [ 401, "" ] => "Teams answered 401 Unauthorized. The workflow does not let postie in. Copy its URL again, whole, and let anyone trigger it."
    },
    "GoogleChat" => { [ 404, "" ] => "Google Chat answered 404 Not Found. No space has this webhook. Someone removed the webhook or the space." },
    "Telegram" => {
      [ 400, '{"ok":false,"description":"Bad Request: chat not found"}' ] => "Telegram answered 400 Bad Request. The bot cannot find this chat. Check the chat ID, and add the bot to the chat.",
      [ 400, '{"ok":false,"parameters":{"migrate_to_chat_id":-1009}}' ] => "Telegram answered 400 Bad Request. The group became a supergroup. Its chat ID is -1009 now, so save that one here.",
      [ 400, "<html>" ] => "Telegram answered 400 Bad Request. It does not take this message.",
      [ 401, "" ] => "Telegram answered 401 Unauthorized. It does not know this bot token. Paste the token that BotFather gives.",
      [ 403, "" ] => "Telegram answered 403 Forbidden. The bot cannot post in this chat. Add it to the chat again, and let it send messages."
    },
    "Matrix" => {
      [ 401, "" ] => "The homeserver answered 401 Unauthorized. It does not know this access token. The user may have signed out, so paste a new one.",
      [ 403, "" ] => "The homeserver answered 403 Forbidden. postie's user is not in this room, or may not post there. Invite it, and accept the invitation as that user."
    },
    "Mattermost" => {
      [ 404, "" ] => "Mattermost answered 404 Not Found. It does not take this message, or someone deleted this webhook.",
      [ 501, "" ] => "Mattermost answered 501 Not Implemented. Incoming webhooks are off on this server."
    }
  }.each do |kind, answers|
    test "#{kind} says in words what its answers mean" do
      answers.each { |(code, body), words| assert_equal words, build(kind).explain(code, body) }
    end
  end

  test "postie waits as long as a chat asks, also when only the body says it" do
    limited = ->(headers, body) { ->(_) { [ 429, headers, [ body.to_json ] ] } }

    assert_equal 9.seconds, send_through("Telegram", &limited.({}, { ok: false, parameters: { retry_after: 9 } })).last.wait
    [ nil, "soon", -3, { a: 1 }, 3.days.to_i + 1 ].each { |wait| assert_nil send_through("Telegram", &limited.({}, { parameters: { retry_after: wait } })).last.wait, wait.inspect }
    [ [], "a", { parameters: [] }, { parameters: "a" } ].each { |body| assert_nil send_through("Telegram", &limited.({}, body)).last.wait, body.inspect }
  end

  # At the URL that Discord gives out, its header counts milliseconds until the whole limit is free again. Its body counts
  # seconds until the next message may go.
  test "postie waits for as many seconds as the body of Discord's answer says, whatever its header says" do
    {
      [ "1877", { retry_after: 0.3, global: false } ] => 1.second,
      [ "1948", { retry_after: 1.948, global: false } ] => 2.seconds,
      [ "64570", { retry_after: 64.57, global: true } ] => 65.seconds,
      [ "65", { retry_after: 64.57, global: true } ] => 65.seconds
    }.each do |(header, body), wait|
      assert_equal wait, wait_for_discord(header, { message: "You are being rate limited.", **body }.to_json), body.inspect
    end
  end

  test "an answer of Discord without a number of seconds leaves the wait to postie, and Cloudflare in front of it says it in its header" do
    [ "", "{}", "[]", *%w[ null "soon" -3 {} 1e400 259201 ].map { %({"retry_after":#{it}}) } ].each do |body|
      assert_nil wait_for_discord("1877", body), body
    end

    { "text/html; charset=UTF-8" => "<!DOCTYPE html><title>Access denied</title>", "text/plain" => "error code: 1015" }.each do |type, body|
      assert_equal 30.minutes, wait_for_discord("1800", body, type:), type
      assert_nil wait_for_discord(nil, body, type:), type
    end
  end

  # ---------- threads ----------

  test "a follow-up joins the thread of the first message, in the way of each platform" do
    answers = {
      "GoogleChat" => [ { thread: { name: "spaces/A/threads/B" } }, "spaces/A/threads/B" ],
      "Telegram" => [ { ok: true, result: { message_id: 42 } }, 42 ],
      "Matrix" => [ { event_id: "$first:example.org" }, "$first:example.org" ]
    }

    roots = answers.to_h do |kind, (answer, root)|
      first, outcome = send_through(kind, conversation: Conversation.new(key: "k1")) { [ 200, {}, [ answer.to_json ] ] }
      assert_equal root, outcome.root, kind
      assert_empty JSON.parse(first.body).keys & [ "reply_parameters", "m.relates_to" ]

      [ kind, send_through(kind, conversation: Conversation.new(key: "k1", root:)).first ]
    end

    assert_equal [ { "threadKey" => "k1" }, "/a/secretkey1?messageReplyOption=REPLY_MESSAGE_FALLBACK_TO_NEW_THREAD" ], [ JSON.parse(roots["GoogleChat"].body)["thread"], roots["GoogleChat"].path ]
    assert_equal({ "message_id" => 42, "allow_sending_without_reply" => true }, JSON.parse(roots["Telegram"].body)["reply_parameters"])
    assert_equal({ "rel_type" => "m.thread", "event_id" => "$first:example.org", "is_falling_back" => true, "m.in_reply_to" => { "event_id" => "$first:example.org" } }, JSON.parse(roots["Matrix"].body)["m.relates_to"])
  end

  test "an answer that is not what a platform sends makes no thread, and the message is still delivered" do
    %w[ GoogleChat Telegram Matrix ].each do |kind|
      [ "", "ok", "[]", '{"result":[],"event_id":5,"thread":{}}', '{"result":{"message_id":"a"},"event_id":"no"}', '{"thread":"a","result":"b"}' ].each do |body|
        outcome = send_through(kind, conversation: Conversation.new(key: "k1")) { [ 200, {}, [ body ] ] }.last

        assert_instance_of Destination::Delivered, outcome, "#{kind} #{body}"
        assert_nil outcome.root, "#{kind} #{body}"
      end
    end
  end

  private
    def build(kind, **setup)
      Destination.const_get(kind).new(name: "deploys", **SETUPS.fetch(kind), **setup)
    end

    def payload = { "text" => "Hello" }
    def hello(conversation: nil) = Destination::Message.new(id: "postie-7", payload:, event: events(:push), conversation:)

    def wait_for_discord(header, body, type: "application/json")
      send_through("Discord") { [ 429, { "content-type" => type, "retry-after" => header }.compact, [ body ] ] }.last.wait
    end

    # One message through a kind to an endpoint on this machine: the request that came, and the outcome.
    def send_through(kind, path: "/a/secretkey1", conversation: nil, &answer)
      endpoint = start_endpoint(&answer)
      destination =
        case kind
        when "Telegram" then build(kind)
        when "Matrix" then build(kind, homeserver: "#{endpoint.url}/")
        else build(kind, webhook_url: "#{endpoint.url}#{path}")
        end
      outcome = stub_const(Destination::Telegram, :API, endpoint.url) { destination.deliver(hello(conversation:)) }

      [ endpoint.requests.pop(true), outcome ]
    end
end
