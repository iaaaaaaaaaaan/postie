require "test_helper"

class Destinations::PreviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @event = events(:push)
  end

  test "a preview is the request that postie would send, without a credential" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks?key=1", sign_in: "bearer", token: "a-secret")

    request = preview(destination, posting("Pushed ", { path: "body.ref" }))["request"]

    assert_equal [ "POST https://api.example.com/hooks?key=1", "Pushed refs/heads/main" ], request.values_at("request_line", "request_body")
    assert_equal [ "Bearer ••••••••", "postie-…" ], request["request_headers"].values_at("authorization", "webhook-id")
    assert_match(/\Av1,/, request.dig("request_headers", "webhook-signature"))
    assert_no_match "a-secret", response.body
  end

  test "the request of a flow that sends the event as it is has its body as it came" do
    @event.update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks")

    assert_equal @event.body, preview(destination, Transform.starter("http")).dig("request", "request_body")
  end

  test "a preview says why postie would send no request" do
    destination = Destination::Http.new(name: "billing", url: "https://api.example.com/a b").tap { it.save!(validate: false) }

    assert_equal({ "error" => "postie cannot read the URL of billing. Edit this destination and paste the URL again." }, preview(destination, Transform.starter("http")))
    assert_equal({ "error" => "Slack needs text, and the text is empty." }, preview(destinations(:deploys), sending({ path: "body.missing" })))
    assert_equal({}, preview(destinations(:deploys), { steps: [] }))
  end

  test "the request to Slack hides the URL that anyone could post to" do
    assert_equal "POST http://127.0.0.1:9••••••••", preview(destinations(:deploys), Transform.starter("slack")).dig("request", "request_line")
  end

  test "the preview of a mail has its sender, also while mail is off" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")

    request = without_mail { preview(destination, sending("Deployed"))["request"] }

    assert_equal({ "request_line" => "To: team@example.com", "request_headers" => { "from" => "postie@example.com", "subject" => "Deployed", "message-id" => "postie-…@example.com" }, "request_body" => "Deployed" }, request)
  end

  test "text that is no transform is an error in words" do
    post destination_preview_path(destinations(:deploys)), params: { transform: "{", event_id: @event.id }

    assert_match(/\AA transform is /, response.parsed_body["error"])
  end

  private
    def preview(destination, transform)
      post destination_preview_path(destination), params: { transform: transform.to_json, event_id: @event.id }
      response.parsed_body
    end
end
