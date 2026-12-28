require "test_helper"

class MembershipsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @platform = Project.create!(name: "Platform")
    @platform.memberships.create!(user: users(:two), admin: true)
    sign_in_as users(:one)
  end

  test "the owner joins a project, whose log says so, and leaves it again" do
    get projects_path
    assert_select ".list-item", /Platform\s+1 user · you are not in it/
    assert_select ".list-item .menu-hint", "You become an admin of it. Its change log says so."
    get wire_path(@platform)
    assert_response :not_found

    2.times { post memberships_path, params: { project_id: @platform.id } }
    follow_redirect!
    assert_select ".list-item", /Platform\s+2 users/
    assert_includes @platform.admins, users(:one)
    get changes_path(@platform)
    assert_select ".change-words > p", 2
    assert_select ".change-words > p", /one@example\.com\s+added the user\s+one@example\.com/

    delete membership_path(@platform.memberships.find_by!(user: users(:one)))
    assert_redirected_to projects_path
    get wire_path(@platform)
    assert_response :not_found
    assert_equal "one@example.com removed the user one@example.com", @platform.change_log.last.sentence
  end

  test "the owner stays while they are the only admin who can sign in" do
    @platform.memberships.create!(user: users(:one))
    users(:two).deactivate

    assert_no_difference -> { Membership.count } do
      delete membership_path(@platform.memberships.find_by!(user: users(:one)))
    end
    assert_redirected_to projects_path
    assert_equal "Platform needs an admin. Make somebody else an admin first.", flash[:alert]
  end

  test "nobody else joins or leaves by an address" do
    sign_in_as users(:two)
    own = @platform.memberships.sole

    assert_no_difference -> { Membership.count } do
      post memberships_path, params: { project_id: @platform.id }
      assert_response :not_found
      delete membership_path(own)
      assert_response :not_found
    end
  end

  test "the owner takes nobody else out by an address of their own" do
    assert_no_difference -> { Membership.count } do
      delete membership_path(@platform.memberships.sole)
      assert_response :not_found
    end
  end
end
