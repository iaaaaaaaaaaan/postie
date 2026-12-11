require "test_helper"

class Users::DeactivationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "create turns off access" do
    post user_deactivation_path(users(:two))

    assert_redirected_to users_path
    assert_not_includes User.active, users(:two)
  end

  test "create refuses to deactivate yourself" do
    post user_deactivation_path(users(:one))

    assert_redirected_to users_path
    assert_equal "You cannot deactivate yourself.", flash[:alert]
    assert_includes User.active, users(:one)

    get users_path
    assert_response :success
  end

  test "destroy turns access back on" do
    delete user_deactivation_path(users(:deactivated))

    assert_redirected_to users_path
    assert_includes User.active, users(:deactivated)
  end
end
