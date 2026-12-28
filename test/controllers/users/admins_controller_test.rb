require "test_helper"

class Users::AdminsControllerTest < ActionDispatch::IntegrationTest
  setup do
    projects(:main).memberships.find_by!(user: users(:two)).update!(admin: true)
    sign_in_as users(:two)
  end

  test "an admin makes another one, and takes it back" do
    post user_admin_path(users(:no_password))
    assert_redirected_to users_path
    assert_equal "no-password@example.com is an admin now.", flash[:notice]
    assert_includes admins, "no-password@example.com"
    assert_equal "two@example.com gave admin rights to no-password@example.com", Change.last.sentence

    delete user_admin_path(users(:no_password))
    assert_redirected_to users_path
    assert_equal "no-password@example.com is no longer an admin.", flash[:notice]
    assert_not_includes admins, "no-password@example.com"
  end

  test "nobody changes their own rights, or those of the owner" do
    assert_no_changes -> { admins } do
      [ users(:one), users(:two) ].each do |user|
        delete user_admin_path(user)
        assert_response :not_found
      end
    end
  end

  private
    def admins
      Project.find_by!(name: "Main").admins.pluck(:email_address)
    end
end
