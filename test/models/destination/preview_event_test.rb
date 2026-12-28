require "test_helper"

class Destination::PreviewEventTest < ActiveSupport::TestCase
  URL = "https://api.example.com/hooks"

  setup { @event = events(:push) }

  test "a preview is the request that postie would send, without a credential" do
    destination = Destination::Http.create!(name: "billing", url: URL, sign_in: "bearer", token: "a-secret")

    request = destination.preview_event(@event, posting("Pushed ", { path: "body.ref" }))[:request]

    assert_equal "POST #{URL}", request[:request_line]
    assert_equal "Pushed refs/heads/main", request[:request_body]
    assert_equal [ "Bearer ••••••••", "postie-…" ], request[:request_headers].values_at("authorization", "webhook-id")
    assert_match(/\Av1,/, request[:request_headers]["webhook-signature"])
    assert_no_match "a-secret", request.to_json
  end

  test "the request of a flow that sends the event as it is has its body as it came" do
    @event.update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))
    destination = Destination::Http.create!(name: "billing", url: URL)

    request = destination.preview_event(@event, Transform.starter("http"))[:request]

    assert_equal @event.body, request[:request_body]
  end

  test "an endpoint gets a message of Amazon SNS as it came, so that it can check the signature too" do
    @event.update!(
      headers: { "x-amz-sns-message-type" => "Notification" },
      body: { Type: "Notification", Message: '{"AlarmName":"checkout-5xx"}', Signature: "EXAMPLE" }.to_json
    )
    destination = Destination::Http.create!(name: "billing", url: URL)

    forwarded = destination.preview_event(@event, Transform.starter("http"))[:request]
    made = destination.preview_event(@event, posting('{"alarm":', { path: "body.Message.AlarmName" }, "}"))[:request]

    assert_equal @event.body, forwarded[:request_body]
    assert_equal '{"alarm":"checkout-5xx"}', made[:request_body]
  end

  test "a preview says why postie would send no request" do
    assert_equal "Slack needs text, and the text is empty.",
      destinations(:deploys).preview_event(@event, sending({ path: "body.missing" }))[:error]
    assert_empty destinations(:deploys).preview_event(@event, { "steps" => [] })
  end

  test "the request to Slack hides the URL that anyone could post to" do
    request = destinations(:deploys).preview_event(@event, Transform.starter("slack"))[:request]

    assert_equal "POST http://127.0.0.1:9••••••••", request[:request_line]
  end
end
