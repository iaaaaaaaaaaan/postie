require "test_helper"
require "test_helpers/draft_test_helper"
require "test_helpers/flow_parts_test_helper"

# What the page of a connection tells of its earlier versions.
class Connections::HistoryTest < ActionDispatch::IntegrationTest
  include DraftTestHelper
  include FlowPartsTestHelper

  setup do
    ends = { source: sources(:github), destination: destinations(:deploys) }
    @connection = Connection.create!(**ends, transform: sending("One"))
    @connection.update!(transform: sending("Two"))
    sign_in_as users(:one)
  end

  test "the page lists who changed what and when, newest first" do
    steps = [ filter_step("f1"), *sending("Two")["steps"] ]
    travel_to(3.hours.from_now) { save_connection @connection, transform: { "steps" => steps } }

    travel_to(5.hours.from_now) { get edit_connection_path(@connection) }

    assert_select "#draft-history summary", /History\s+2 earlier versions/
    assert_equal [
      "one@example.com added a step, about 2 hours ago Saved",
      "Someone changed the message, about 5 hours ago",
      "Someone saved it, about 5 hours ago"
    ], css_select(".history-version p:first-child").map { |line| line.text.squish }
  end

  test "the history names each person apart, also two people of one name and one named like the owner's address" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com", deactivated_at: nil)
    [ :one, :two, :no_password, :deactivated ].each_with_index do |person, n|
      sign_in_as users(person)
      save_connection @connection, user: users(person), transform: sending(n.to_s)
    end

    get edit_connection_path(@connection)

    assert_equal [
      "one@example.com (deactivated@example.com)",
      "Alex Kim (no-password@example.com)",
      "Alex Kim (two@example.com)",
      "one@example.com",
      "Someone",
      "Someone"
    ], css_select(".history-who").map(&:text)
  end

  test "a connection with one version, or with none from before postie kept them, has no history to show" do
    [ 1, 0 ].each do |kept|
      @connection.versions.offset(kept).delete_all
      get edit_connection_path(@connection)

      assert_response :success
      assert_select "#draft-history > *", false
    end
  end

  test "a version that was made for another kind of destination says so" do
    endpoint = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks")
    @connection.update!(destination: endpoint, transform: posting("{}"))

    get edit_connection_path(@connection)

    assert_equal [ "Made for Slack" ] * 2, css_select(".history-version .tag").map(&:text)
  end
end
