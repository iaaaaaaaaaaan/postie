require "test_helper"

class Changes::DeletionsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "a deletion says how long it has, and nothing once it is taken back or done" do
    freeze_time do
      sources(:shop).delete_later
      deletion = Change.last
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => 30 }, response.parsed_body)

      Change::Undo.new(deletion, by: users(:two)).run
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => nil }, response.parsed_body)

      sources(:shop).delete_later
      deletion = Change.last
      travel 31.seconds
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => 0 }, response.parsed_body, "postie is late")

      deletion.finish_deletion
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => nil }, response.parsed_body, "done")
    end

    get change_deletion_path(0)
    assert_equal({ "seconds" => nil }, response.parsed_body)
  end

  test "when the time is over, the page of what goes leads to the change log, also when postie is late" do
    source, destination = sources(:github), destinations(:deploys)
    connection = Connection.create!(source:, destination:, transform: sending("A push"))
    pages = { source => source_path(source), destination => edit_destination_path(destination) }

    pages.merge(connection => edit_connection_path(connection)).each do |thing, page|
      thing.delete_later
      get page
      assert_response :success

      travel 31.seconds
      get page
      assert_redirected_to changes_path(at: thing.change_place)
      Change.last.update_columns(deletes_at: nil)
    end
  end
end
