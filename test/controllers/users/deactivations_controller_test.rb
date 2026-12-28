require "test_helper"

class Users::DeactivationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "create turns off access" do
    post user_deactivation_path(users(:two))

    assert_redirected_to users_path
    assert_not_includes User.active, users(:two)
  end

  test "the notices name the person apart, also from another of one name and from the owner" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com")

    post user_deactivation_path(users(:two))
    assert_equal "Deactivated Alex Kim (two@example.com).", flash[:notice]

    delete user_deactivation_path(users(:deactivated))
    assert_equal "Reactivated one@example.com (deactivated@example.com).", flash[:notice]

    post user_deactivation_path(users(:deactivated))
    assert_equal "Deactivated one@example.com (deactivated@example.com).", flash[:notice]
  end

  test "create refuses to deactivate the owner" do
    post user_deactivation_path(users(:one))

    assert_redirected_to users_path
    assert_equal "The owner cannot be deactivated.", flash[:alert]
    assert_includes User.active, users(:one)
  end

  test "destroy turns access back on" do
    delete user_deactivation_path(users(:deactivated))

    assert_redirected_to users_path
    assert_includes User.active, users(:deactivated)
  end

  test "a press on a page from before somebody was removed changes nothing" do
    Current.set(actor: users(:one)) { users(:two).memberships.destroy_all }

    post user_deactivation_path(users(:two))

    assert_response :not_found
    assert_select "h1", "There is nothing here"
    assert_includes User.active, users(:two)
  end

  test "for anybody but the owner there is no such address" do
    sign_in_as users(:two)

    assert_no_changes -> { User.active.ids.sort } do
      without_sso { post user_deactivation_path(users(:no_password)) }
      assert_response :not_found

      delete user_deactivation_path(users(:deactivated))
      assert_response :not_found
    end
  end
end
