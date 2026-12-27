require "test_helper"

class TransformLoggingTest < ActionDispatch::IntegrationTest
  test "what a person types into a message is in no log: not when they try it, save it, or use an earlier version" do
    sign_in_as users(:one)
    transform = sending("a-secret ", { path: "body.sender.login" }).to_json

    log = capture_log do
      post destination_preview_path(destinations(:deploys)), params: { transform:, event_id: events(:push).id }
      assert_includes response.parsed_body.dig("request", "request_body"), "a-secret"
      post destination_test_path(destinations(:deploys)), params: { transform:, event_id: events(:push).id }

      post connections_path, params: { connection: { source_id: sources(:github).id, destination_id: destinations(:deploys).id, transform: } }
      connection = Connection.last
      patch connection_path(connection), params: { connection: { transform: sending("a-secret\0").to_json } }
      assert_response :unprocessable_content
      patch connection_path(connection), params: { connection: { transform: transform.sub("a-secret", "a-secret 2") } }
      get edit_connection_path(connection)
      get connection_version_path(connection, connection.versions.last), as: :json
      assert_includes response.body, "a-secret"
    end

    [ "PreviewsController#create", "TestsController#create", "INSERT INTO \"connection_versions\"" ].each { assert_match it, log }
    assert_no_match "a-secret", log
  end

  test "the name of a case, which a person types, is in no log when postie keeps why it sent nothing" do
    rules = [ { value: { path: "body", fns: [] }, op: "is empty" } ]
    flow = { steps: [ { id: "r1", type: "route", otherwise: [], cases: [ { id: "c1", label: "a-secret", match: "all", rules:, steps: [] } ] } ] }

    log = capture_log do
      Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: flow)
      perform_enqueued_jobs { sources(:github).events.create!(headers: {}, body: "{}") }
    end

    assert_match "The a-secret case took this event", Delivery.sole.skip_reason
    assert_match "\"skip_reason\"", log
    assert_no_match "a-secret", log
  end
end
