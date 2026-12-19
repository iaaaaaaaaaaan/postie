require "test_helper"

class LostFieldsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending({ path: "body.sender.login" }))
    @lost = @connection.lost_fields.create!(path: "body.sender.login", read_as: [ "text" ], topics: [ "push" ], since: 1.hour.ago, last_had_id: events(:push).id, last_event_id: events(:push).id)
  end

  test "the editor says what the message misses, and offers the new field" do
    @lost.update!(moved_to: "body.actor.login", fix: { "body.sender.login" => "body.actor.login" })
    sign_in_as users(:one)

    get edit_connection_path(@connection)

    assert_select "#lost-fields .tone-warning", /A field is missing from the events of github.*without sender.login, and with actor.login instead/m
    assert_select "#lost-fields button[data-moves=?]", { "body.sender.login" => "body.actor.login" }.to_json, "Use actor.login instead"
    assert_select "[data-transform-editor-lost-value=?]", events(:push).id.to_s
  end

  test "the editor offers nothing when postie does not know that the new field is enough" do
    @lost.update!(moved_to: "body.actor.login")
    sign_in_as users(:one)

    get edit_connection_path(@connection)

    assert_select "#lost-fields button", 1
    assert_select "#lost-fields button", "Got it"
  end

  test "Got it closes only the fields that the person saw, and the card goes" do
    other = @connection.lost_fields.create!(**@lost.attributes.except("id", "path"), path: "body.ref")
    sign_in_as users(:one)

    delete lost_fields_path(ids: [ @lost.id ]), as: :turbo_stream

    assert_select "turbo-stream[action=remove][target=lost-fields]"
    assert_equal [ true, false ], [ @lost, other ].map { it.reload.closed_at? }
    get edit_connection_path(@connection)
    assert_select "#lost-fields code", "ref"
  end

  test "Got it needs a session" do
    delete lost_fields_path(ids: [ @lost.id ])

    assert_redirected_to new_session_path
    assert_not @lost.reload.closed_at?
  end
end
