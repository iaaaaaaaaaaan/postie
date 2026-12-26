require "test_helper"

class Destinations::PreviewsControllerTest < ActionDispatch::IntegrationTest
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

  test "the request of a flow that sends the event as it is has its body as it came" do
    @event.update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))

    preview Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks"), Transform.starter("http")

    assert_equal @event.body, response.parsed_body["results"].find { it["id"] == @event.id }.dig("request", "request_body")
  end

  test "a request that postie does not send is an error" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/")

    preview destination, { mode: "javascript", code: "return { body, headers: { 'webhook-id': '1' } }" }

    assert_equal [ "error", "postie sets webhook-id itself." ], response.parsed_body["results"].last.values_at("status", "message")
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

  test "a preview says that the end of a message is cut" do
    preview destinations(:deploys), { mode: "javascript", code: "return { text: 'a'.repeat(40_001) }" }

    assert_equal "Slack takes at most 40,000 characters, so the end is cut. The whole message has 40,001.", response.parsed_body["results"].last["cut"]
  end

  test "the preview of a mail has its sender, also while mail is off" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")

    without_mail { preview destination, sending("Deployed") }

    assert_equal({ "request_line" => "To: team@example.com", "request_headers" => { "from" => "postie@example.com", "subject" => "Deployed", "message-id" => "postie-…@example.com" }, "request_body" => "Deployed" }, response.parsed_body["results"].last["request"])
  end

  test "an event that is too large for the editor is left out before it loads" do
    large = sources(:github).events.create!(headers: {}, body: { pad: "x" * Source::Examples::LARGEST }.to_json)

    post destination_preview_path(destinations(:deploys)), params: { transform: Transform.starter("slack").to_json, event_id: @event.id, event_ids: [ @event.id, large.id ] }

    assert_equal [ @event.id ], response.parsed_body["results"].map { it["id"] }
  end

  test "text that is no transform is an error in words" do
    post destination_preview_path(destinations(:deploys)), params: { transform: "{", event_id: @event.id, event_ids: [ @event.id ] }

    assert_match(/\AA transform is /, response.parsed_body["results"].sole["message"])
  end

  private
    def preview(destination, transform)
      post destination_preview_path(destination), params: { transform: transform.to_json, event_id: @event.id, event_ids: [ @event.id, @other.id ] }
    end
end
