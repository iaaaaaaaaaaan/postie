require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/raw_server"

class Destinations::TestsControllerTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  setup { sign_in_as users(:one) }

  test "a test sends the event for real, each time with an id of its own, and keeps nothing" do
    endpoint = start_endpoint { [ 202, {}, [ "queued" ] ] }
    destination = forward(url: endpoint.url)
    events(:push).update!(body: %({ "ref": "refs/heads/main", "size": 1.0, "id": 12345678901234567890 }))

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
    403 => "It does not let postie in.",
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

  test "an endpoint that never finishes its answer holds nobody for long" do
    endpoint = RawServer.new { |client| client.write("HTTP/1.1 200 OK\r\n") && RawServer.drip(client, "x-a: 1\r\n") }

    stub_const(TestDelivery, :TIME_LIMIT, 0.5) { Timeout.timeout(5) { send_test forward(url: endpoint.url), Transform.starter("http") } }

    assert_equal({ "status" => "error", "title" => "The test failed", "text" => "The endpoint did not answer in time.", "answer" => nil }, response.parsed_body)
  ensure
    endpoint.stop
  end

  test "a test lets other requests run while it waits, but not with a large event in memory" do
    destination = forward(url: start_endpoint.url)
    marks = 0
    env = { "puma.mark_as_io_bound" => -> { marks += 1 } }

    stub_const(Transform, :LARGE_EVENT, 1) do
      send_test destination, Transform.starter("http"), env: env
    end
    assert_equal 0, marks

    send_test destination, Transform.starter("http"), env: env
    assert_equal 1, marks
  end

  test "an event that the transform skips, or fails on, goes nowhere" do
    endpoint = start_endpoint
    destination = forward(url: endpoint.url)

    send_test destination, { steps: [] }
    assert_equal [ "skip", "Nothing sent", "The transform skipped this event, so nothing went to billing." ], response.parsed_body.values_at("status", "title", "text")

    send_test destination, posting({ path: "body.missing" })
    assert_equal [ "error", "The test failed", "The body is empty." ], response.parsed_body.values_at("status", "title", "text")
    assert_empty endpoint.requests
  end

  test "a test says when postie cannot read the URL" do
    send_test Destination::Http.new(name: "billing", url: "https://example.com/a b").tap { it.save!(validate: false) }, Transform.starter("http")

    assert_equal [ "error", "The test failed", "postie cannot read the URL of billing. Edit this destination and paste the URL again." ], response.parsed_body.values_at("status", "title", "text")
  end

  private
    def send_test(destination, transform, **)
      params = { transform: transform.to_json, event_id: events(:push).id }
      post(destination_test_path(destination), params:, **)
    end
end
