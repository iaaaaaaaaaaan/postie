require "test_helper"

class Owner::Users::DeactivationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "the owner deactivates somebody whose project they are not in, and lets them in again" do
    mina = User.create!(email_address: "mina@example.com")
    payments = Project.create!(name: "Payments", users: [ mina ])
    mina.sessions.create!

    post owner_user_deactivation_path(mina)
    assert_redirected_to owner_users_path
    assert_predicate mina.reload, :deactivated_at?
    assert_empty mina.sessions

    delete owner_user_deactivation_path(mina)
    assert_not mina.reload.deactivated_at?
    assert_equal [ payments ], mina.projects
  end

  test "the owner stays on the page where they pressed" do
    post owner_user_deactivation_path(users(:two)), headers: { "Referer" => "http://#{host}#{users_path}" }

    assert_redirected_to users_path
  end

  test "the notices name the person apart, also from another of one name and from the owner" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com")

    post owner_user_deactivation_path(users(:two))
    assert_equal "Deactivated Alex Kim (two@example.com).", flash[:notice]

    delete owner_user_deactivation_path(users(:deactivated))
    assert_equal "Reactivated one@example.com (deactivated@example.com).", flash[:notice]
  end

  test "nobody deactivates the owner" do
    post owner_user_deactivation_path(users(:one))

    assert_redirected_to owner_users_path
    assert_equal "The owner cannot be deactivated.", flash[:alert]
    assert_includes User.active, users(:one)
  end

  test "for anybody but the owner there is no such address, also for an admin" do
    projects(:main).memberships.find_by!(user: users(:two)).update!(admin: true)
    sign_in_as users(:two)

    assert_no_changes -> { User.active.ids.sort } do
      without_sso { post owner_user_deactivation_path(users(:no_password)) }
      assert_response :not_found

      delete owner_user_deactivation_path(users(:deactivated))
      assert_response :not_found
    end
  end
end
