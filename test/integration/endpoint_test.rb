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
    assert_equal [ "postie-#{delivery.id}" ] * 2, [ first, second ].map { it.headers["webhook-id"] }
    assert_equal 60, second.headers["webhook-timestamp"].to_i - first.headers["webhook-timestamp"].to_i
    assert [ first, second ].all? { signed?(it, destination.signing_secret) }

    attempt = delivery.attempts.first
    assert_equal "POST #{endpoint.url}", attempt.request_line
    assert_equal first.headers.slice(*%w[ webhook-id webhook-timestamp webhook-signature ]), attempt.request_headers.slice(*%w[ webhook-id webhook-timestamp webhook-signature ])
    assert_equal "Bearer ••••••••", attempt.request_headers["authorization"]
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

  test "the log has no credential that a transform holds, whether it runs, fails or is refused" do
    sign_in_as users(:one)
    event = events(:push)
    endpoint = start_endpoint { |request| [ 401, {}, [ "no #{request.headers["authorization"]}" ] ] }
    destination = forward(url: endpoint.url)
    code = ->(text) { { mode: "javascript", code: text }.to_json }
    deliver = -> { post hook_path(sources(:github).token), params: BODY.dup; perform_enqueued_jobs }
    works, fails, stored_never = [ "'Bearer a-secret'", "a_secret", "'Bearer a-secret' } } // \0" ].map { code.("return { body, headers: { Authorization: #{it} } }") }

    log = capture_log do
      post destination_preview_path(destination), params: { transform: works, event_id: event.id, event_ids: [ event.id ] }, as: :json
      assert_equal "Bearer ••••••••", response.parsed_body.dig("results", 0, "request", "request_headers", "authorization")
      post destination_test_path(destination), params: { transform: works, event_id: event.id }, as: :json
      assert_equal "no Bearer [FILTERED]", response.parsed_body["answer"]

      post connections_path, params: { connection: { source_id: sources(:github).id, destination_id: destination.id, transform: works } }
      assert_redirected_to connections_path
      deliver.call
      assert_equal "no Bearer [FILTERED]", Attempt.sole.response_body

      patch connection_path(Connection.sole), params: { connection: { transform: stored_never } }
      assert_response :unprocessable_content
      patch connection_path(Connection.sole), params: { connection: { transform: fails } }
      assert_redirected_to connections_path
      deliver.call
      assert_equal "Line 1: 'a_secret' is not defined", Delivery.last.last_error
    end

    [ "PreviewsController#create", "TestsController#create", "INSERT INTO \"connections\"", "UPDATE \"connections\"", "INSERT INTO \"attempts\"", "\"last_error\"" ].each { assert_match it, log }
    assert_no_match(/a.secret/, log)
  end

  private
    def connect_to(url, **config)
      forward(url:, **config).tap { |destination| Connection.create!(source: sources(:github), destination:, transform: Transform.starter("http")) }
    end

    def receive(body)
      perform_enqueued_jobs(at: Time.current) { post hook_path(sources(:github).token), params: body.dup, headers: { "content-type" => "application/json" } }
    end
end
