require "test_helper"

class TransformLoggingTest < ActionDispatch::IntegrationTest
  test "what a person types into a message is in no log: not when they try it, save it, or use an earlier version" do
    sign_in_as users(:one)
    connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Pushed"))
    texts = { s1: [ { t: "text", text: "a-secret" } ].to_json }
    draft = { began_from: connection.reload.setup_digest, event_id: events(:push).id, texts: }
    pill = { t: "value", value: { path: "body.ref", fns: [ { fn: "fallback", value: "a-secret" } ] } }.to_json

    log = capture_log do
      patch connection_draft_path(connection), params: { draft: }
      assert_includes response.body, "a-secret"
      get connection_draft_pill_path(connection, part: pill, step: "s1", place: "text")
      post connection_draft_test_path(connection), params: { draft: }
      patch connection_path(connection), params: { draft: }
      patch connection_path(connection), params: { draft: { began_from: connection.reload.setup_digest, texts: { s1: [ { t: "text", text: "a-secret\0" } ].to_json } } }
      assert_response :unprocessable_content
      patch connection_draft_version_path(connection, connection.versions.first), params: { draft: }
      get edit_connection_path(connection)
    end

    [ "PillsController#show", "TestsController#create", "INSERT INTO \"drafts\"", "INSERT INTO \"connection_versions\"" ].each { |line| assert_match line, log }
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
