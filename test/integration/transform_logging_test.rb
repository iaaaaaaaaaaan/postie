require "test_helper"
require "test_helpers/sender_streams"

class TransformLoggingTest < ActionDispatch::IntegrationTest
  include SenderStreams

  CODE = "const key = 'a-secret'\nreturn { text: `${key} ${body.sender.login}` }"

  test "the code of a person is in no log: not when they save it, use an earlier version, or a source changes" do
    sign_in_as users(:one)

    log = capture_log do
      post connections_path, params: { connection: { source_id: sources(:github).id, destination_id: destinations(:deploys).id, transform: { mode: "javascript", code: CODE }.to_json } }
      connection = Connection.last
      patch connection_path(connection), params: { connection: { transform: { mode: "javascript", code: "#{CODE} // 2" }.to_json } }
      get edit_connection_path(connection)
      get connection_version_path(connection, connection.versions.last), as: :json
      assert_includes response.body, "a-secret"

      stream_to(sources(:github), :github, 60, random: Random.new(1)) { |payload, n| n < 50 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }
      Shape.judge
      assert connection.lost_fields.any?
    end

    assert_match "INSERT INTO \"connection_versions\"", log
    assert_match "INSERT INTO \"lost_fields\"", log
    assert_no_match "a-secret", log
  end
end
