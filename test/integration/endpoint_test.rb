require "test_helper"
require "test_helpers/endpoint_test_helper"

class EndpointTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  BODY = '{"note":"a private note","amount":10}'

  test "an endpoint gets the body of a webhook, with one id on every try" do
    answers = [ [ 503, {}, [ "busy" ] ], [ 200, {}, [ "ok" ] ] ]
    endpoint = start_endpoint { answers.shift }
    destination = connect_to endpoint.url, sign_in: "bearer", token: "secret-token"

    freeze_time
    receive BODY
    travel 1.minute
    perform_enqueued_jobs(at: Time.current)

    delivery = Delivery.sole
    assert delivery.delivered?
    first, second = Array.new(2) { endpoint.requests.pop(true) }
    assert_equal [ BODY, BODY ], [ first.body, second.body ]
    assert_equal [ "postie-#{delivery.id}-#{delivery.created_at.to_i}" ] * 2, [ first, second ].map { it.headers["webhook-id"] }
    assert_equal 60, second.headers["webhook-timestamp"].to_i - first.headers["webhook-timestamp"].to_i
    assert [ first, second ].all? { signed?(it, destination.signing_secret) }

    attempt = delivery.attempts.first
    assert_equal "POST #{endpoint.url}", attempt.request_line
    assert_equal first.headers.slice(*%w[ webhook-id webhook-timestamp webhook-signature ]), attempt.request_headers.slice(*%w[ webhook-id webhook-timestamp webhook-signature ])
    assert_equal "Bearer ••••••••", attempt.request_headers["authorization"]
  end

  test "a message has an ID of its own when a restored backup gives its delivery the number of a lost one" do
    endpoint = start_endpoint { [ 200, {}, [] ] }
    connect_to endpoint.url

    receive BODY
    lost = Delivery.sole
    lost.event.destroy!
    ApplicationRecord.connection.execute "UPDATE sqlite_sequence SET seq = #{lost.id - 1} WHERE name = 'deliveries'"
    travel 1.minute
    receive BODY

    lost_id, new_id = Array.new(2) { endpoint.requests.pop(true).headers["webhook-id"] }
    assert_equal lost.id, Delivery.sole.id
    assert_not_equal lost_id, new_id
  end

  test "the URL of an endpoint stands nowhere in the database as it is, also when the endpoint repeats it" do
    endpoint = start_endpoint { |request| [ 404, {}, [ "Cannot POST #{request.path}" ] ] }
    connect_to "#{endpoint.url}/in/private-path?key=private-key"

    receive BODY
    endpoint.stop
    receive BODY

    refused, unsent = Attempt.order(:id).to_a
    assert_equal "POST #{endpoint.url}/in/private-path?key=private-key", refused.request_line
    assert_equal "Cannot POST /in/private-path?key=private-key", refused.response_body
    assert_match(/The request to the endpoint failed/, unsent.error)
    assert_empty tables_with(/private-(path|key)/)
  end

  test "the log has no credential, no secret, no message and no answer" do
    sign_in_as users(:one)
    endpoint = start_endpoint { [ 400, {}, [ "a private answer" ] ] }

    log = capture_log do
      { sign_in: "bearer", token: "secret-1" }.then { |config| post destinations_path, params: { kind: "http", destination: { name: "billing", url: "#{endpoint.url}/?key=private-key", **config } } }
      assert_redirected_to edit_destination_path(Destination.find_by!(name: "billing"))
      { sign_in: "basic", user: "private-user", password: "secret-2" }.then { |config| patch destination_path(Destination.find_by!(name: "billing")), params: { destination: config } }
      { sign_in: "header", header_name: "x-api-key", header_value: "secret-3" }.then { |config| patch destination_path(Destination.find_by!(name: "billing")), params: { destination: config } }

      Connection.create!(source: sources(:github), destination: Destination.find_by!(name: "billing"), transform: Transform.starter("http"))
      post hook_path(sources(:github).token), params: BODY.dup
      perform_enqueued_jobs
    end

    assert_equal "secret-3", endpoint.requests.pop(true).headers["x-api-key"]
    assert_match "INSERT INTO \"attempts\"", log
    assert_no_match(/secret-\d|whsec_|private|#{Regexp.escape(Destination.find_by!(name: "billing").signing_secret.delete_prefix("whsec_"))}/, log)
  end

  test "the log does not have the last answer of a destination" do
    endpoint = start_endpoint { [ 503, {}, [] ] }
    destination = connect_to(endpoint.url)

    log = capture_log do
      post hook_path(sources(:github).token), params: +"{}"
      perform_enqueued_jobs at: Time.current
    end

    assert_equal "503 Service Unavailable", destination.reload.last_answer
    assert_no_match "Service Unavailable", log
  end

  private
    # As a backup has them.
    def tables_with(text)
      database = ApplicationRecord.connection
      database.tables.select { |table| database.select_rows("SELECT * FROM #{table}").to_s.match?(text) }
    end

    def connect_to(url, **config)
      forward(url:, **config).tap { |destination| Connection.create!(source: sources(:github), destination:, transform: Transform.starter("http")) }
    end

    def receive(body)
      perform_enqueued_jobs(at: Time.current) { post hook_path(sources(:github).token), params: body.dup, headers: { "content-type" => "application/json" } }
    end
end
