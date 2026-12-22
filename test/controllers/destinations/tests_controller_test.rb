require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/raw_server"

class Destinations::TestsControllerTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  setup { sign_in_as users(:one) }

  test "a test sends the event for real, each time with an id of its own, and keeps nothing" do
    endpoint = start_endpoint { [ 202, {}, [ "queued" ] ] }
    destination = forward(url: endpoint.url)

    assert_no_difference -> { Delivery.count + Attempt.count + Connection.count } do
      2.times { send_test destination, Transform.starter("http") }
    end

    assert_equal({ "status" => "send", "title" => "Test accepted", "text" => "The endpoint answered 202 Accepted.", "answer" => "queued" }, response.parsed_body)
    first, second = Array.new(2) { endpoint.requests.pop(true) }
    assert_equal events(:push).body, first.body
    assert signed?(first, destination.signing_secret)
    assert_match(/\Apostie-test-\h{16}\z/, first.headers["webhook-id"])
    assert_not_equal first.headers["webhook-id"], second.headers["webhook-id"]
  end

  {
    302 => "It points to another URL, and postie follows no redirect. Use the URL that it points to.",
    401 => "It refused postie's credentials.",
    404 => "Nothing is at this URL. The route moved or is gone.",
    422 => "It does not take this message.",
    429 => "It asked postie to slow down.",
    500 => "It failed on its side."
  }.each do |status, meaning|
    test "an answer of #{status} comes back in words" do
      endpoint = start_endpoint { [ status, {}, [ "no" ] ] }

      send_test forward(url: endpoint.url), Transform.starter("http")

      assert_equal({ "status" => "error", "title" => "The test was refused", "text" => "The endpoint answered #{status} #{Rack::Utils::HTTP_STATUS_CODES[status]}. #{meaning}", "answer" => "no" }, response.parsed_body)
    end
  end

  test "a test to the metadata service of a cloud fails, says why, and sends it not a byte" do
    metadata_service do |service|
      send_test forward(url: service.url), Transform.starter("http")

      text = "The request to the endpoint failed. postie sends no request to localhost, which is at 127.0.0.1, the metadata service of a cloud."
      assert_equal({ "status" => "error", "title" => "The test failed", "text" => text, "answer" => nil }, response.parsed_body)
      assert_equal "", service.connection
    end
  end

  test "a test of a flow that sends the event as it is sends its body as it came" do
    endpoint = start_endpoint
    events(:push).update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))

    send_test forward(url: endpoint.url), Transform.starter("http")

    assert_equal "send", response.parsed_body["status"]
    assert_equal events(:push).body, endpoint.requests.pop(true).body
  end

  test "Slack says what it does not like" do
    endpoint = start_endpoint { [ 403, {}, [ "invalid_token" ] ] }
    destination = Destination::Slack.create!(name: "alerts", webhook_url: "#{endpoint.url}/services/T000/B000/secret")

    send_test destination, Transform.starter("slack")

    assert_equal [ "The test was refused", "Slack answered 403 Forbidden. It does not let postie in.", "invalid_token" ], response.parsed_body.values_at("title", "text", "answer")
  end

  test "a chat says in its answer what is wrong, and a test starts no thread" do
    endpoint = start_endpoint { [ 400, {}, [ '{"ok":false,"description":"Bad Request: chat not found"}' ] ] }
    destination = Destination::Telegram.create!(name: "on call", bot_token: "123456789:#{"a" * 35}", chat_id: "-100123")

    assert_no_difference -> { Conversation.count } do
      stub_const(Destination::Telegram, :API, endpoint.url) { send_test destination, sending("Hello").merge("thread" => "body.ref") }
    end

    assert_equal "Telegram answered 400 Bad Request. The bot cannot find this chat. Check the chat ID, and add the bot to the chat.", response.parsed_body["text"]
  end

  test "an endpoint that never finishes its answer holds nobody for long" do
    endpoint = RawServer.new { |client| client.write("HTTP/1.1 200 OK\r\n") && RawServer.drip(client, "x-a: 1\r\n") }

    stub_const(TestDelivery, :TIME_LIMIT, 0.5) { Timeout.timeout(5) { send_test forward(url: endpoint.url), Transform.starter("http") } }

    assert_equal({ "status" => "error", "title" => "The test failed", "text" => "The endpoint did not answer in time.", "answer" => nil }, response.parsed_body)
  ensure
    endpoint.stop
  end

  test "an endpoint that nobody runs" do
    endpoint = start_endpoint
    endpoint.stop

    send_test forward(url: endpoint.url), Transform.starter("http")

    assert_equal [ "error", "The test failed" ], response.parsed_body.values_at("status", "title")
    assert_match(/\AThe request to the endpoint failed\. /, response.parsed_body["text"])
  end

  test "an event that the transform skips, or fails on, goes nowhere" do
    endpoint = start_endpoint
    destination = forward(url: endpoint.url)

    send_test destination, { mode: "javascript", code: "return null" }
    assert_equal [ "skip", "Nothing sent", "The transform skipped this event, so nothing went to billing." ], response.parsed_body.values_at("status", "title", "text")

    send_test destination, { mode: "javascript", code: "return { body, path: '/a/../b' }" }
    assert_equal [ "error", "The test failed", "The path goes under the endpoint URL, like /orders/42." ], response.parsed_body.values_at("status", "title", "text")
    assert_empty endpoint.requests
  end

  test "a test needs a session" do
    sign_out
    send_test destinations(:deploys), Transform.starter("slack")

    assert_redirected_to new_session_path
  end

  private
    def send_test(destination, transform)
      post destination_test_path(destination), params: { transform: transform.to_json, event_id: events(:push).id }
    end
end
