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

  test "create refuses to deactivate the owner, also with SSO off and for another user" do
    post user_deactivation_path(users(:one))
    assert_equal "The owner cannot be deactivated.", flash[:alert]

    sign_in_as users(:two)
    without_sso { post user_deactivation_path(users(:one)) }

    assert_redirected_to users_path
    assert_equal "The owner cannot be deactivated.", flash[:alert]
    assert_includes User.active, users(:one)
  end

  test "create refuses to deactivate yourself" do
    sign_in_as users(:two)
    without_sso { post user_deactivation_path(users(:two)) }

    assert_redirected_to users_path
    assert_equal "You cannot deactivate yourself.", flash[:alert]
    assert_includes User.active, users(:two)

    without_sso { get users_path }
    assert_response :success
  end

  test "destroy turns access back on" do
    delete user_deactivation_path(users(:deactivated))

    assert_redirected_to users_path
    assert_includes User.active, users(:deactivated)
  end

  test "with several projects, only the owner deactivates a user, who may be in one that others are not in" do
    Project.create!(name: "Payments")
    sign_in_as users(:two)

    without_sso do
      get users_path
      assert_select ".list-item .menu", false

      post user_deactivation_path(users(:no_password))
      assert_equal "Only the owner deactivates or reactivates users.", flash[:alert]
      assert_includes User.active, users(:no_password)
    end
  end

  test "with SSO on, only the owner deactivates or reactivates a user" do
    sign_in_as users(:two)

    assert_no_changes -> { User.active.ids.sort } do
      post user_deactivation_path(users(:no_password))
      assert_redirected_to users_path
      assert_equal "Only the owner deactivates or reactivates users.", flash[:alert]

      delete user_deactivation_path(users(:deactivated))
      assert_redirected_to users_path
      assert_equal "Only the owner deactivates or reactivates users.", flash[:alert]
    end

    without_sso { post user_deactivation_path(users(:no_password)) }
    assert_not_includes User.active, users(:no_password)
  end
end
