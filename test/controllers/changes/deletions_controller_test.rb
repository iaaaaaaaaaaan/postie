require "test_helper"

class Changes::DeletionsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "a deletion says how long it has, and nothing once it is taken back or done" do
    freeze_time do
      sources(:shop).delete_later
      deletion = Change.last
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => 30 }, response.parsed_body)

      travel 31.seconds
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => 0 }, response.parsed_body, "postie is late")

      Change::Undo.new(deletion, by: users(:two)).run
      get change_deletion_path(deletion)
      assert_equal({ "seconds" => nil }, response.parsed_body)
    end

    sources(:shop).delete_later
    deletion = Change.last
    deletion.update_columns(deletes_at: 1.second.ago)
    deletion.finish_deletion
    get change_deletion_path(deletion)
    assert_equal({ "seconds" => nil }, response.parsed_body, "done")

    get change_deletion_path(0)
    assert_equal({ "seconds" => nil }, response.parsed_body)
  end

  test "only a person who is signed in can ask" do
    sources(:shop).delete_later
    sign_out

    get change_deletion_path(Change.last)
    assert_redirected_to new_session_path
  end
end
