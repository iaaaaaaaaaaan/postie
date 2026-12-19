require "test_helper"
require "test_helpers/agent_test_helper"

# What a client sees. The cases follow https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http
# and the specification of MCP Events.
class McpControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include AgentTestHelper

  setup { @agent = create_agent }

  test "whoever has no token, or a wrong one, hears nothing but that" do
    [ nil, "", "pmcp_#{"a" * 40}", @agent.access_token_digest, sources(:github).token ].each do |token|
      mcp "server/discover", token: token

      assert_response :unauthorized
      assert_equal [ "Bearer", "" ], [ response.headers["www-authenticate"], response.body ]
    end

    post mcp_path, params: +"{"
    assert_response :unauthorized
    post mcp_path(token: @agent.new_access_token), params: +"{}"
    assert_response :unauthorized, "a token in the URL would be in many logs"
  end

  test "the token of another kind of destination, or of a deleted agent, is none" do
    token = @agent.new_access_token
    @agent.destroy!
    mcp "events/list", token: token

    assert_response :unauthorized
  end

  test "only POST, as this version of the protocol has no stream" do
    %i[ get put patch delete options ].each do |verb|
      public_send verb, mcp_path, headers: { "Authorization" => "Bearer #{@agent.new_access_token}" }

      assert_response :method_not_allowed
      assert_equal "POST", response.headers["allow"]
    end
  end

  test "a page of another site cannot speak for anyone" do
    { "https://evil.example.com" => :forbidden, "null" => :forbidden, "http://www.example.com" => :ok }.each do |origin, status|
      mcp "server/discover", headers: { "Origin" => origin }

      assert_response status, origin
    end
  end

  test "it says which version it speaks, what it can, and who it is" do
    answer = mcp("server/discover", id: "a")

    assert_response :ok
    assert_equal "application/json", response.media_type
    assert_equal [ "2.0", "a" ], answer.values_at("jsonrpc", "id")
    result = answer["result"]
    assert_equal({ "resultType" => "complete", "supportedVersions" => [ "2026-07-28" ], "capabilities" => { "extensions" => { "io.modelcontextprotocol/events" => {} } }, "ttlMs" => 3_600_000, "cacheScope" => "private" }, result.except("instructions", "_meta"))
    assert_equal({ "name" => "postie", "version" => Rails.root.join("version.txt").read.strip }, result.dig("_meta", "io.modelcontextprotocol/serverInfo"))
  end

  test "an older client learns which version there is" do
    post_raw({ jsonrpc: "2.0", id: 0, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "old", version: "1" } } }.to_json)
    assert_error 400, -32022, { "supported" => [ "2026-07-28" ], "requested" => "2025-11-25" }

    mcp "events/list", headers: { "MCP-Protocol-Version" => "2025-11-25" }, meta: { "io.modelcontextprotocol/protocolVersion": "2025-11-25" }
    assert_error 400, -32022, { "supported" => [ "2026-07-28" ], "requested" => "2025-11-25" }

    post_raw({ jsonrpc: "2.0", id: 0, method: "tools/list" }.to_json, "MCP-Protocol-Version" => "2025-11-25")
    assert_error 400, -32022, { "supported" => [ "2026-07-28" ], "requested" => "2025-11-25" }
  end

  test "the headers say what the body says" do
    [ { "MCP-Protocol-Version" => nil }, { "MCP-Protocol-Version" => "2025-11-25" }, { "Mcp-Method" => nil }, { "Mcp-Method" => "events/list" }, { "Mcp-Name" => nil }, { "Mcp-Name" => "other" } ].each do |headers|
      mcp "events/subscribe", { name: "webhook.received" }, headers: headers

      assert_error 400, -32020, nil, headers
    end

    mcp "events/subscribe", { name: "webhook.received" }, headers: { "Mcp-Name" => "=?base64?#{Base64.strict_encode64("webhook.received")}?=" }
    assert_error 200, -32602
    mcp "events/list", headers: { "Mcp-Name" => nil }
    assert_response :ok
  end

  test "each request says its version and what its client can" do
    [ "protocolVersion", "clientCapabilities" ].each do |name|
      mcp "events/list", meta: { "io.modelcontextprotocol/#{name}": nil }

      assert_error 400, -32602
    end
    assert_response :bad_request
  end

  test "a body that is no request" do
    { "{" => -32700, "\xff".b => -32700, '{"a":1,"a":2}' => -32700, "[]" => -32600, "1" => -32600, "{}" => -32600, '{"jsonrpc":"1.0","id":1,"method":"a"}' => -32600,
      '{"jsonrpc":"2.0","id":null,"method":"a"}' => -32600, '{"jsonrpc":"2.0","id":{},"method":"a"}' => -32600, '{"jsonrpc":"2.0","id":1,"result":{}}' => -32600,
      '{"jsonrpc":"2.0","id":1,"method":"a","params":[]}' => -32600 }.each do |body, code|
      post_raw body

      assert_error 400, code, nil, body
      assert_not response.parsed_body.key?("id"), body
    end

    post_raw "x" * 65.kilobytes
    assert_response :content_too_large
  end

  test "a notification is taken, and nothing comes back" do
    post_raw({ jsonrpc: "2.0", method: "notifications/cancelled", params: {} }.to_json)

    assert_response :accepted
    assert_empty response.body
  end

  test "methods that postie does not have" do
    %w[ tools/list events/poll events/stream ping destroy subscriptions/listen ].each do |method|
      mcp method, { name: ("webhook.received" if method.start_with?("events/")) }.compact

      assert_error 404, -32601
    end
  end

  test "an agent sees the sources by their names and ids, and nothing else of them" do
    event = mcp("events/list").dig("result", "events").sole

    assert_equal [ "webhook.received", [ "webhook" ] ], event.values_at("name", "delivery")
    assert_equal Source.order(:name).map { { "const" => it.id.to_s, "title" => it.name } }, event.dig("inputSchema", "properties", "source", "oneOf")
    assert_equal "object", event.dig("payloadSchema", "type")
    Source.find_each { |source| assert_no_match source.token, response.body }

    Source.destroy_all
    assert_empty mcp("events/list").dig("result", "events")
  end

  test "an agent subscribes after its URL showed that it wants events, and hears that a person has to decide" do
    endpoint = start_agent_endpoint
    freeze_time

    answer = assert_difference(-> { Subscription.count }) { subscribe "#{endpoint.url}/hooks" }

    assert_response :ok
    subscription = Subscription.last
    assert_equal({
      "resultType" => "complete", "id" => subscription.uid, "refreshBefore" => 1.day.from_now.utc.iso8601, "cursor" => nil, "truncated" => false,
      "deliveryStatus" => { "active" => true, "lastError" => nil, "throttled" => true }
    }, answer["result"].except("_meta"))
    assert_equal "waiting", answer.dig("result", "_meta", "postie/approval")
    assert_match(/\Asub_\h{32}\z/, subscription.uid)
    assert_equal [ sources(:github), @agent, true ], [ subscription.source, subscription.destination, subscription.waiting? ]

    check = endpoint.requests.pop(true)
    assert signed?(check, SECRET)
    assert_match(/\Amsg_verification_\h{64}\z/, check.headers["webhook-id"])
    assert_equal subscription.uid, check.headers["x-mcp-subscription-id"]
    assert_equal %w[ type challenge ], JSON.parse(check.body).keys
  end

  test "the same call again renews the subscription, without another check, and says how it fares" do
    endpoint = start_agent_endpoint
    first = subscribe("#{endpoint.url}/hooks")["result"]
    subscription = Subscription.last
    subscription.approve(users(:one))
    subscription.deliveries.create!(event: events(:push), status: :delivered, delivered_at: Time.zone.local(2026, 12, 1))
    endpoint.requests.clear

    again = assert_no_difference(-> { Subscription.count }) { subscribe "#{endpoint.url}/hooks", secret: OTHER_SECRET, ttlMs: nil }["result"]

    assert_equal [ first["id"], nil ], again.values_at("id", "refreshBefore")
    assert_equal({ "active" => true, "lastDeliveryAt" => "2026-12-01T00:00:00Z", "lastError" => nil }, again["deliveryStatus"])
    assert_equal "approved", again.dig("_meta", "postie/approval")
    assert_empty endpoint.requests
    assert_equal OTHER_SECRET, subscription.reload.secret
  end

  test "for how long is up to the agent, within limits" do
    url = "#{start_agent_endpoint.url}/hooks"
    freeze_time
    { 3_600_000 => 1.hour, 1 => 1.minute, 10**12 => 30.days }.each do |ttl, granted|
      assert_equal granted.from_now.utc.iso8601, subscribe(url, ttlMs: ttl).dig("result", "refreshBefore")
    end
    [ "1", 1.5, -0.5, [] ].each { subscribe(url, ttlMs: it); assert_error 200, -32602 }
  end

  test "an agent whose events are delayed or fail hears that, and nothing of the answers" do
    endpoint = start_agent_endpoint
    url = "#{endpoint.url}/hooks"
    subscribe url
    freeze_time
    subscription = Subscription.last
    subscription.approve(users(:one))
    subscription.update_columns(full_until: 5.minutes.from_now)
    assert_equal [ true, 300_000 ], subscribe(url).dig("result", "deliveryStatus").values_at("throttled", "retryAfterMs")

    subscription.update_columns(full_until: nil)
    delivery = subscription.deliveries.create!(event: events(:push))
    { [ 404, nil ] => "http_4xx", [ 503, nil ] => "http_5xx", [ nil, "The agent did not answer in time." ] => "timeout", [ nil, "The request to the agent failed. SSL_connect returned=1" ] => "tls_error", [ nil, "The request to the agent failed. Connection refused" ] => "connection_refused" }.each do |(response_code, error), reason|
      delivery.attempts.create!(response_code:, error:, response_body: "a private answer", request_body: "{}", sent_at: Time.current, duration: 1)

      assert_equal({ "active" => true, "lastError" => reason }, subscribe(url).dig("result", "deliveryStatus"))
      assert_no_match "private", response.body
    end
  end

  {
    "does not send the nonce back" => [ ->(_) { [ 200, {}, [ '{"challenge":"another"}' ] ] }, "challenge_failed" ],
    "answers with no JSON" => [ ->(_) { [ 200, {}, [ "ok" ] ] }, "challenge_failed" ],
    "points elsewhere" => [ ->(_) { [ 307, { "location" => "http://127.0.0.1:9/" }, [] ] }, "challenge_failed" ],
    "refuses" => [ ->(_) { [ 404, {}, [ "a private page" ] ] }, "http_4xx" ],
    "fails" => [ ->(_) { [ 500, {}, [] ] }, "http_5xx" ]
  }.each do |problem, (answer, reason)|
    test "a URL that #{problem} gets no events" do
      endpoint = start_endpoint(&answer)

      assert_no_difference(-> { Connection.count }) { subscribe "#{endpoint.url}/hooks" }

      assert_error 200, -32027, { "reason" => reason }
      assert_no_match "private", response.body
      assert_equal 1, endpoint.requests.size
    end
  end

  test "a URL where nobody is, and one that is not public, get no events" do
    endpoint = start_endpoint
    endpoint.stop
    subscribe "#{endpoint.url}/hooks"
    assert_error 200, -32027, { "reason" => "connection_refused" }

    subscribe "https://localhost/hooks"
    assert_error 200, -32602
    assert_equal "delivery.url: localhost has no public address, and postie sends the events of an agent to no other.", response.parsed_body.dig("error", "message")
    assert_equal 0, Subscription.count
  end

  test "a subscription that is not right" do
    url = "#{start_agent_endpoint.url}/hooks"
    {
      { name: "other.event" } => [ -32023, { "kind" => "event" } ], { name: 1 } => [ -32602 ],
      { arguments: nil } => [ -32602 ], { arguments: {} } => [ -32602 ], { arguments: { source: "0" } } => [ -32602 ], { arguments: { source: sources(:github).id } } => [ -32602 ],
      { arguments: { source: sources(:github).name } } => [ -32602 ], { arguments: { source: sources(:github).id.to_s, more: 1 } } => [ -32602 ],
      { delivery: nil } => [ -32602 ], { delivery: { url:, secret: SECRET } } => [ -32026, { "feature" => "deliveryMode", "value" => nil } ],
      { delivery: { mode: "push", url:, secret: SECRET } } => [ -32026, { "feature" => "deliveryMode", "value" => "push" } ],
      { delivery: { mode: "webhook", url: } } => [ -32602 ], { delivery: { mode: "webhook", url:, secret: "a" * 40 } } => [ -32602 ],
      { delivery: { mode: "webhook", url: "http://agent.example.com/", secret: SECRET } } => [ -32602 ], { delivery: { mode: "webhook", url: [], secret: SECRET } } => [ -32602 ],
      { delivery: { mode: "webhook", url: "mailto:ops", secret: SECRET } } => [ -32602 ], { delivery: { mode: "webhook", url: "https://a:b@agent.example.com/", secret: SECRET } } => [ -32602 ]
    }.each do |change, (code, data)|
      params = { name: "webhook.received", arguments: { source: sources(:github).id.to_s }, delivery: { mode: "webhook", url:, secret: SECRET }, **change }
      mcp "events/subscribe", params, headers: { "Mcp-Name" => params[:name].to_s }

      change[:name] == 1 ? assert_error(400, -32020) : assert_error(200, code, data, change)
    end
    assert_equal 0, Subscription.count
  end

  test "after a refusal the agent cannot ask for the same again, until a person deletes it" do
    url = "#{start_agent_endpoint.url}/hooks"
    subscribe url
    Subscription.last.refuse(users(:one))

    subscribe url
    assert_error 200, -32024, { "reason" => "A person refused this subscription in postie." }
    unsubscribe url
    assert_error 200, -32023, { "kind" => "subscription" }

    Connection.find(Subscription.last.connection_id).destroy!
    assert_equal "waiting", subscribe(url).dig("result", "_meta", "postie/approval")
  end

  test "an agent ends its own subscription" do
    url = "#{start_agent_endpoint.url}/hooks"
    subscribe url
    Subscription.last.approve(users(:one))

    assert_equal "complete", unsubscribe(url)["result"]["resultType"]
    assert Subscription.last.ended?
    assert_equal({ "resultType" => "complete" }, response.parsed_body["result"].except("_meta"))

    unsubscribe url
    assert_error 200, -32023, { "kind" => "subscription" }
  end

  test "one agent does nothing to what another one has" do
    other = create_agent(name: "Triage bot")
    url = "#{start_agent_endpoint.url}/hooks"
    mine = subscribe(url)["result"]["id"]
    theirs = subscribe(url, token: other.new_access_token, secret: OTHER_SECRET)["result"]["id"]
    assert_not_equal mine, theirs

    unsubscribe url, token: other.new_access_token
    unsubscribe url, token: other.new_access_token
    assert_error 200, -32023, { "kind" => "subscription" }
    assert_equal [ mine, SECRET ], Subscription.sole.then { [ it.uid, it.secret ] }
  end

  test "a URL is checked for each agent, and only a few times a minute" do
    endpoint = start_endpoint { [ 404, {}, [] ] }
    6.times { subscribe "#{endpoint.url}/#{it}" }
    assert_error 200, -32025, { "limit" => "verifications", "max" => 5 }

    subscribe "#{endpoint.url}/a", token: create_agent(name: "Triage bot").new_access_token
    assert_error 200, -32025, nil, "nor with another agent at the same host"
    assert_equal 5, endpoint.requests.size

    travel 61.seconds
    subscribe "#{endpoint.url}/b"
    assert_error 200, -32027
  end

  test "an agent has so many subscriptions and no more" do
    url = "#{start_agent_endpoint.url}/hooks"
    stub_const(Destination::Agent, :MAX_SUBSCRIPTIONS, 1) do
      subscribe url
      subscribe url
      assert_response :ok
      assert response.parsed_body.key?("result"), "a renewal is no other one"

      subscribe "#{url}/b"
      assert_error 200, -32025, { "limit" => "subscriptions", "max" => 1 }
    end
  end

  test "the log and the queue have no token, no secret and no URL of an agent" do
    endpoint = start_agent_endpoint
    log = capture_log do
      subscribe "#{endpoint.url}/hooks?key=a-private-key"
      assert_response :ok
      mcp "events/list", token: "pmcp_a-wrong-token"
      get mcp_path(key: "a-token-in-the-query")
      Subscription.last.refuse(users(:one))
      perform_enqueued_jobs
    end

    assert_match "SubscriptionRefusedJob", log
    assert_no_match(/pmcp_|whsec_|a-private-key|a-token-in|#{endpoint.url}|#{SECRET.delete_prefix("whsec_")}|#{@agent.access_token_digest}/, log)
    assert_equal 2, endpoint.requests.size
  end

  private
    def post_raw(body, headers = {})
      post mcp_path, params: body, headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{@agent.new_access_token}", **headers }
    end

    def assert_error(status, code, data = nil, message = nil)
      assert_response status, message
      error = response.parsed_body["error"]
      assert_equal code, error["code"], "#{message} #{error}"
      assert_predicate error["message"], :present?
      assert_equal data, error["data"] if data
    end
end
