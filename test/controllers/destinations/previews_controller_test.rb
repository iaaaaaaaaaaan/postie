require "test_helper"
require "test_helpers/agent_test_helper"

class Destinations::PreviewsControllerTest < ActionDispatch::IntegrationTest
  include AgentTestHelper

  setup do
    sign_in_as users(:one)
    @event = events(:push)
    @other = sources(:github).events.create!(headers: {}, body: '{"ref":null}')
  end

  test "each event gets its outcome, and the open one the request that postie would send" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks?key=1", sign_in: "bearer", token: "a-secret")

    preview destination, { mode: "javascript", code: "console.log(body.ref); return body.ref ? { body: { ref: body.ref }, path: '/pushes' } : null" }

    other, push = response.parsed_body["results"]
    assert_equal({ "id" => @other.id, "logs" => [ "null" ], "status" => "skip" }, other)
    assert_equal [ @event.id, "send", [ "refs/heads/main" ], { "body" => { "ref" => "refs/heads/main" }, "path" => "/pushes" } ], push.values_at("id", "status", "logs", "payload")
    assert_equal [ "POST https://api.example.com/hooks/pushes?key=1", '{"ref":"refs/heads/main"}' ], push["request"].values_at("request_line", "request_body")
    assert_equal [ "Bearer ••••••••", "postie-…" ], push.dig("request", "request_headers").values_at("authorization", "webhook-id")
    assert_match(/\Av1,/, push.dig("request", "request_headers", "webhook-signature"))
    assert_no_match "a-secret", response.body
  end

  test "a request that postie does not send is an error" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/")

    preview destination, { mode: "javascript", code: "return { body, headers: { 'webhook-id': '1' } }" }

    assert_equal [ "error", "postie sets webhook-id itself." ], response.parsed_body["results"].last.values_at("status", "message")
  end

  test "an agent gets its event as MCP Events has it, and never its own doing" do
    agent = create_agent(acts_as: "octocat")
    subscription = subscription_of(agent, "https://agent.example.com/hooks?key=a-secret", approved: false)

    preview agent, Transform.starter("agent"), subscription_id: subscription.id
    request = response.parsed_body["results"].last["request"]
    assert_equal "POST https://agent.example.com/hooks?key=••••••••", request["request_line"]
    assert_equal [ "postie-event-#{@event.id}", "webhook.received", @event.payload ], JSON.parse(request["request_body"]).values_at("eventId", "name", "data")
    assert_equal subscription.uid, request["request_headers"]["x-mcp-subscription-id"]
    assert_no_match(/a-secret|whsec_/, response.body)

    @event.update_columns(body: { sender: { login: "Octocat" } }.to_json)
    preview agent, Transform.starter("agent"), subscription_id: subscription.id
    assert_equal({ "turned_away" => "Octocat caused this event, and that is Release bot itself. postie never sends an agent its own doing." }, response.parsed_body["results"].last["request"])
  end

  test "a flow of steps and Slack go the same way" do
    preview destinations(:deploys), Transform.starter("slack")

    assert_equal %w[ send send ], response.parsed_body["results"].map { it["status"] }
    assert_equal "POST http://127.0.0.1:9••••••••", response.parsed_body["results"].last.dig("request", "request_line")
  end

  test "a preview says whom it could not mention, what reads as text, and which thread it joins" do
    destination = Destination::Discord.create!(name: "alerts", webhook_url: "https://discord.com/api/webhooks/1/secret")

    preview destination, { mode: "javascript", code: "return { text: `${discord.person(body.pusher?.name)} *pushed*` }", thread: "body.ref" }

    push = response.parsed_body["results"].last
    assert_equal [ "Nobody in Users has the GitHub login octocat, so it stays plain text." ], push["missing"]
    assert_equal [ { "t" => "text", "text" => "octocat " }, { "t" => "text", "text" => "pushed", "bold" => true } ], push["shown"]
    assert_equal "refs/heads/main", push["thread"]
    assert_no_match "secret", response.body
  end

  test "the preview of a mail has its sender, also while mail is off" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")

    without_mail { preview destination, sending("Deployed") }

    assert_equal({ "request_line" => "To: team@example.com", "request_headers" => { "from" => "postie@example.com", "subject" => "Deployed", "message-id" => "postie-…@example.com" }, "request_body" => "Deployed" }, response.parsed_body["results"].last["request"])
  end

  test "events that are too much together are left out before they load" do
    large = sources(:github).events.create!(headers: {}, body: { pad: "x" * Source::RECENT_BYTES }.to_json)

    post destination_preview_path(destinations(:deploys)), params: { transform: Transform.starter("slack").to_json, event_id: @event.id, event_ids: [ @event.id, large.id ] }, as: :json

    assert_equal [ @event.id ], response.parsed_body["results"].map { it["id"] }
  end

  test "text that is no transform is an error in words" do
    post destination_preview_path(destinations(:deploys)), params: { transform: "{", event_id: @event.id, event_ids: [ @event.id ] }, as: :json

    assert_match(/\AA transform is /, response.parsed_body["results"].sole["message"])
  end

  test "preview needs a session" do
    sign_out
    preview destinations(:deploys), Transform.starter("slack")

    assert_redirected_to new_session_path
  end

  private
    def preview(destination, transform, **subscription)
      post destination_preview_path(destination, **subscription), params: { transform: transform.to_json, event_id: @event.id, event_ids: [ @event.id, @other.id ] }, as: :json
    end
end
