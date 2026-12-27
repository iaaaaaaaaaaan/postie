require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/raw_server"

class TestDeliveryTest < ActiveSupport::TestCase
  include EndpointTestHelper

  test "a test sends the event for real, each time with an id of its own, and keeps nothing" do
    endpoint = start_endpoint { [ 202, {}, [ "queued" ] ] }
    destination = forward(url: endpoint.url)
    events(:push).update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))

    assert_no_difference -> { Delivery.count + Attempt.count + Connection.count } do
      result = 2.times.map { send_test destination, Transform.starter("http") }.last

      assert_equal [ "send", "Test accepted", "The endpoint answered 202 Accepted.", "queued" ], result.to_h.values
    end

    first, second = Array.new(2) { endpoint.requests.pop(true) }
    assert_equal events(:push).body, first.body
    assert signed?(first, destination.signing_secret)
    assert_match(/\Apostie-test-\h{16}\z/, first.headers["webhook-id"])
    assert_not_equal first.headers["webhook-id"], second.headers["webhook-id"]
  end

  {
    302 => "It points to another URL, and postie follows no redirect. Use the URL that it points to.",
    401 => "It refused postie's credentials.",
    403 => "It does not let postie in.",
    404 => "Nothing is at this URL. The route moved or is gone.",
    422 => "It does not take this message.",
    429 => "It asked postie to slow down.",
    500 => "It failed on its side."
  }.each do |status, meaning|
    test "an answer of #{status} comes back in words" do
      endpoint = start_endpoint { [ status, {}, [ "no" ] ] }

      result = send_test forward(url: endpoint.url), Transform.starter("http")

      answer = "The endpoint answered #{status} #{Rack::Utils::HTTP_STATUS_CODES[status]}."
      assert_equal [ "error", "The test was refused", "#{answer} #{meaning}", "no" ], result.to_h.values
    end
  end

  test "an endpoint that never finishes its answer holds nobody for long" do
    endpoint = RawServer.new { |client| client.write("HTTP/1.1 200 OK\r\n") && RawServer.drip(client, "x-a: 1\r\n") }

    result = stub_const(TestDelivery, :TIME_LIMIT, 0.5) do
      Timeout.timeout(5) { send_test forward(url: endpoint.url), Transform.starter("http") }
    end

    assert_equal [ "error", "The test failed", "The endpoint did not answer in time.", nil ], result.to_h.values
  ensure
    endpoint.stop
  end

  test "an event that the transform skips, or fails on, goes nowhere" do
    endpoint = start_endpoint
    destination = forward(url: endpoint.url)

    skipped = send_test(destination, { "steps" => [] })
    failed = send_test(destination, posting({ path: "body.missing" }))

    assert_equal "Nothing sent", skipped.title
    assert_equal "The transform skipped this event, so nothing went to billing.", skipped.text
    assert_equal [ "error", "The test failed", "The body is empty.", nil ], failed.to_h.values
    assert_empty endpoint.requests
  end

  test "a test says when postie cannot read the URL" do
    destination = Destination::Http.new(name: "billing", url: "https://example.com/a b").tap { |unread| unread.save!(validate: false) }

    result = send_test(destination, Transform.starter("http"))

    assert_equal "The test failed", result.title
    assert_equal "postie cannot read the URL of billing. Edit this destination and paste the URL again.", result.text
  end

  private
    def send_test(destination, transform)
      TestDelivery.new(destination:, event: events(:push), transform:).deliver { }
    end
end
