require "test_helper"
require "test_helpers/endpoint_test_helper"

# The kinds that post a message to a chat: their setup, their request, and their answers in words.
class Destination::ChatsTest < ActiveSupport::TestCase
  include EndpointTestHelper

  URLS = { "Slack" => "https://hooks.slack.com/services/T000/B000/secret", "Discord" => "https://discord.com/api/webhooks/1234/secret-Key_1" }

  # ---------- setup ----------

  {
    "Slack" => [ "https://hooks.slack.com/workflows/a-b_c/1", "http://127.0.0.1:3901/status/404" ],
    "Discord" => [ "https://canary.discord.com/api/v10/webhooks/1/a", "https://discordapp.com/api/webhooks/1/a?thread_id=2" ]
  }.each do |kind, urls|
    test "#{kind} accepts each form of its URL" do
      [ URLS.fetch(kind), *urls ].each { |webhook_url| assert build(kind, webhook_url:).valid?, webhook_url }
    end
  end

  {
    "Slack" => [
      [
        nil,
        "",
        "https://hooks.slack.com/",
        "http://hooks.slack.com/services/a",
        "https://hooks.slack.com.example.com/services/a",
        "https://hooks.slack.com@example.com/a",
        "https://hooks.slack.com/@example.com",
        "https://hooks.slack.com/a?b",
        "https://hooks.slack.com/a#b",
        "http://example.com/\nhttps://hooks.slack.com/a",
        "https://hooks.slack.com/é",
        "http://127.0.0.1/a",
        "http://127.0.0.1:80@example.com/a",
        "http://127.0.0.1:a/",
        "http://localhost:3901/a"
      ],
      "Webhook URL must start with https://hooks.slack.com/"
    ],
    "Discord" => [ [ "", "http://discord.com/api/webhooks/1/a", "https://discord.com.example.com/api/webhooks/1/a", "https://discord.com@example.com/api/webhooks/1/a", "https://discord.com/api/webhooks/1/a?wait=false", "https://discord.com/api/webhooks/1/a\nb" ], "Webhook URL must start with https://discord.com/api/webhooks/" ]
  }.each do |kind, (urls, message)|
    test "#{kind} refuses what it cannot post to" do
      urls.each { |webhook_url| assert_equal [ message ], build(kind, webhook_url:).tap(&:validate).errors.full_messages, webhook_url.inspect }
    end
  end

  test "a URL that is saved and cannot be read makes no request, and the error does not have it" do
    URLS.each_key do |kind|
      destination = build(kind, webhook_url: "https://example.com/secret|secret")

      [ -> { destination.deliver(hello) }, -> { destination.preview(hello) } ].each do |use|
        error = assert_raises(Destination::Unready, kind, &use)
        assert_equal [ "postie cannot read the URL of deploys. Edit this destination and paste the URL again.", nil ], [ error.message, error.cause ], kind
      end
    end
    assert_raises(Destination::Unready) { Destination::Slack.new(name: "deploys").deliver(hello) }
  end

  test "the database has no readable secret of any kind" do
    URLS.each do |kind, url|
      destination = build(kind).tap(&:save!)

      assert_no_match(/secret/, Destination.connection.select_value("SELECT config FROM destinations WHERE id = #{destination.id}"))
      assert_equal url, Destination.find(destination.id).webhook_url
    end
  end

  # ---------- the request ----------

  test "Discord says whether it kept the message, also in the forum post that its URL names" do
    { "/a/secretkey1" => "/a/secretkey1?wait=true", "/a/secretkey1?thread_id=5" => "/a/secretkey1?thread_id=5&wait=true" }.each do |path, expected|
      received, outcome = send_through("Discord", path:)

      assert_equal [ "POST", expected, "application/json", JSON.generate(payload) ], [ received.method, received.path, received.headers["content-type"], received.body ]
      assert_instance_of Destination::Delivered, outcome
    end
  end

  test "nothing that postie keeps, shows or logs has a secret, even when the other side says it back" do
    URLS.each_key do |kind|
      received = outcome = nil
      log = capture_log { received, outcome = send_through(kind, path: "/a/secretkey1?key=secretkey&token=secret%2Btoken") { |request| [ 400, {}, [ "refused #{request.path} secret+token" ] ] } }

      assert_match(/secret/, received.path)
      assert_no_match(/secret/, outcome.exchange.to_h.to_json, kind)
      assert_no_match(/secret/, build(kind).preview(hello).to_json, kind)
      assert_no_match(/secret/, log, kind)
    end
  end

  test "an error on the way has no secret either" do
    outcome = build("Discord", webhook_url: "http://127.0.0.1:1/secretkey1").deliver(hello)

    assert_instance_of Destination::Retry, outcome
    assert_match(/\AThe request to Discord failed\./, outcome.exchange.error)
    assert_no_match(/secret/, outcome.exchange.to_h.to_json)
  end

  # ---------- the answer ----------

  test "Slack says in words what its answers mean, and what a person does then" do
    again = "Open your app at api.slack.com/apps. Under Incoming Webhooks, copy the URL again or add a new webhook. Then edit this destination and paste the URL."
    other = "add a webhook for another channel at api.slack.com/apps and paste its URL into this destination."
    gone = "Slack answered 404 Not Found. Nothing is at this URL. Someone removed the webhook, or a part of the URL is wrong. #{again}"
    no_channel = "Slack answered 404 Not Found. The channel of this webhook does not exist any more. #{other.upcase_first}"
    {
      **%w[ no_service no_service_id no_active_hooks no_team ].to_h { [ [ 404, it ], gone ] },
      **%w[ channel_not_found user_not_found ].to_h { [ [ 404, it ], no_channel ] },
      [ 403, "invalid_token" ] => "Slack answered 403 Forbidden. The last part of this URL is wrong or does not work any more. #{again}",
      [ 302, "" ] => "Slack answered 302 Found. This URL is not complete. #{again}",
      [ 410, "channel_is_archived" ] => "Slack answered 410 Gone. The channel of this webhook is archived. Unarchive the channel in Slack, or #{other}",
      [ 403, "posting_to_general_channel_denied" ] => "Slack answered 403 Forbidden. The person who made this webhook is not allowed to post in this channel. Ask an admin of your Slack workspace, or #{other}",
      [ 403, "action_prohibited" ] => "Slack answered 403 Forbidden. An admin of your Slack workspace does not allow this webhook to post. Ask the admin to allow it.",
      [ 403, "team_disabled" ] => "Slack answered 403 Forbidden. This Slack workspace is not active any more. Use a webhook from another workspace.",
      [ 400, "invalid_payload" ] => "Slack answered 400 Bad Request. It does not take this message."
    }.each { |(code, body), words| assert_equal words, build("Slack").explain(code, body), body }
  end

  test "Discord says in words what its answers mean" do
    {
      [ 404, '{"message":"Unknown Webhook","code":10015}' ] => "Discord answered 404 Not Found. Someone deleted this webhook or its channel. Make a new webhook.",
      [ 400, '{"message":"…","code":220001}' ] => "Discord answered 400 Bad Request. This webhook posts to a forum. Add ?thread_id= and the ID of one of its posts to the URL.",
      [ 400, "[1]" ] => "Discord answered 400 Bad Request. It does not take this message.",
      [ 204, "" ] => "Discord answered 204 No Content."
    }.each { |(code, body), words| assert_equal words, build("Discord").explain(code, body) }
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

  private
    def build(kind, webhook_url: URLS.fetch(kind)) = Destination.const_get(kind).new(name: "deploys", webhook_url:)

    def payload = { "text" => "Hello" }
    def hello = Destination::Message.new(id: "postie-7", payload:, event: events(:push))

    def wait_for_discord(header, body, type: "application/json")
      send_through("Discord") { [ 429, { "content-type" => type, "retry-after" => header }.compact, [ body ] ] }.last.wait
    end

    # One message through a kind to an endpoint on this machine: the request that came, and the outcome.
    def send_through(kind, path: "/a/secretkey1", &answer)
      endpoint = start_endpoint(&answer)
      outcome = build(kind, webhook_url: "#{endpoint.url}#{path}").deliver(hello)

      [ endpoint.requests.pop(true), outcome ]
    end
end
