require "test_helper"

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  test "connects with a live session" do
    cookies.signed[:session_id] = users(:one).sessions.create!.id

    connect

    assert_equal users(:one), connection.current_user
  end

  test "rejects a session that has ended" do
    cookies.signed[:session_id] = users(:one).sessions.create!(created_at: 8.days.ago).id

    assert_reject_connection { connect }
  end

  test "rejects a visitor" do
    assert_reject_connection { connect }
  end
end
