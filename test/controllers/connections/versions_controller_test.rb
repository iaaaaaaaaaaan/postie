require "test_helper"

class Connections::VersionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("One"))
    @connection.update!(transform: sending("Two"))
  end

  test "a version gives its transform and the kind it was made for, and no cache keeps it" do
    sign_in_as users(:one)

    get connection_version_path(@connection, @connection.versions.last), as: :json

    assert_equal({ "kind" => "slack", "transform" => sending("One") }, response.parsed_body)
    assert_equal "no-store", response.headers["cache-control"]
  end

  test "a version is only under its own connection" do
    sign_in_as users(:one)
    other = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Other"))

    get connection_version_path(other, @connection.versions.last), as: :json

    assert_response :not_found
  end

  test "a version needs a session" do
    get connection_version_path(@connection, @connection.versions.last)

    assert_redirected_to new_session_path
  end

  test "the editor lists who changed what and when, newest first" do
    sign_in_as users(:one)
    travel_to(3.hours.from_now) { patch connection_path(@connection), params: { connection: { transform: { mode: "javascript", code: "return null" }.to_json } } }

    travel_to(5.hours.from_now) { get edit_connection_path(@connection) }

    assert_select ".editor-history summary", /History\s+2 earlier versions/
    assert_equal [ "one@example.com switched it to JavaScript, about 2 hours ago", "Someone changed the message, about 5 hours ago", "Someone saved it, about 5 hours ago" ], css_select(".history-version p:first-child").map { it.text.squish }
    assert_select ".history-version [data-made-for]", 3
  end

  test "the history names each person apart, also two people of one name and one named like the owner's address" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com", deactivated_at: nil)
    [ :one, :two, :no_password, :deactivated ].each_with_index do |person, n|
      sign_in_as users(person)
      patch connection_path(@connection), params: { connection: { transform: { mode: "javascript", code: "return #{n}" }.to_json } }
    end

    get edit_connection_path(@connection)

    assert_equal [ "one@example.com (deactivated@example.com)", "Alex Kim (no-password@example.com)", "Alex Kim (two@example.com)", "one@example.com", "Someone", "Someone" ],
      css_select(".history-who").map(&:text)
  end

  test "a connection with one version, or with none from before postie kept them, has no history to show" do
    sign_in_as users(:one)

    [ 1, 0 ].each do |kept|
      @connection.versions.offset(kept).delete_all
      get edit_connection_path(@connection)

      assert_response :success
      assert_select ".editor-history summary, .history-version", false
      assert_select ".editor-history > :not([hidden])", false
    end
  end

  test "a form that comes back with an error does not take the draft for the saved version" do
    sign_in_as users(:one)

    patch connection_path(@connection), params: { connection: { transform: "{}" } }

    assert_response :unprocessable_content
    assert_equal({ "kind" => "slack", "transform" => sending("Two") }, JSON.parse(css_select(".editor-history").sole["data-saved"]))
  end
end
