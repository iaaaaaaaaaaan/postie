require "test_helper"

class Owner::UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner, @mina = users(:one), users(:two)
    @payments = Project.create!(name: "Payments")
    @payments.memberships.create!(user: @mina, admin: true)
    sign_in_as @owner
  end

  test "the owner sees everybody, where they are, and what there is to do" do
    User.create!(email_address: "emma@example.com")
    luis = User.create!(email_address: "luis@example.com", full_name: "Luis Ortega")
    luis.sessions.create!(signed_in_with: :sso, created_at: 12.minutes.ago)

    get owner_users_path

    assert_equal [
      [ "Luis Ortega", "luis@example.com · signed in 12 min ago", nil, nil, [ "Main", "Payments", "Deactivate" ] ],
      [ "emma@example.com", nil, nil, "In no project", [ "Main", "Payments", "Make owner", "Deactivate" ] ],
      [ "no-password@example.com", nil, nil, "Main", [ "Make owner", "Deactivate" ] ],
      [ "one@example.com", nil, "Owner", "Main", [] ],
      [ "two@example.com", nil, nil, "Main, Payments (admin)", [ "Make owner", "Deactivate" ] ],
      [ "deactivated@example.com", nil, "Deactivated", "Main", [ "Reactivate" ] ]
    ], listed_users
    assert_select ".panel-title", "Waiting for access"
  end

  test "with SCIM on, whom the identity provider deactivated has no menu, and the owner reads why" do
    with_scim do
      @mina.provision(active: false)
      get owner_users_path

      row = css_select(".list-item").find { |user| user.text.include?("two@example.com") }
      assert_equal [
        "Your identity provider deactivated them, and only it can reactivate them.",
        "Main, Payments (admin)"
      ], row.css(".list-body").map(&:text)
      assert_empty row.css(".menu")
    end
  end

  test "the list of projects leads to all users, and the page of one project deactivates nobody" do
    get users_path
    assert_select ".project-menu a[href=?]", owner_users_path, "All users"
    assert_select ".list-item .menu-item", text: "Deactivate", count: 0

    @payments.destroy!
    get users_path
    assert_select "a[href=?]", owner_users_path, false
    assert_select ".list-item .menu-item", "Deactivate"
  end

  test "the owner adds somebody to a project that they are not in themselves" do
    luis = User.create!(email_address: "luis@example.com")

    2.times { post owner_user_memberships_path(luis, project_id: @payments) }

    assert_redirected_to owner_users_path
    assert_equal "Added luis@example.com to Payments.", flash[:notice]
    assert_equal [ @payments ], luis.projects
    assert_not_includes @payments.admins, luis
    assert_equal "one@example.com added the user luis@example.com", @payments.change_log.last.sentence
  end

  test "for anybody but the owner there are no such addresses, also for an admin" do
    sign_in_as @mina

    get owner_users_path
    assert_response :not_found
    assert_no_difference -> { Membership.count } do
      post owner_user_memberships_path(users(:no_password), project_id: @payments)
      assert_response :not_found
    end
  end

  private
    def listed_users
      css_select(".list-item").map do |user|
        parts = %w[ .list-title .list-subtitle .badge .list-body ].map { |part| user.at_css(part)&.text }
        [ *parts, user.css(".menu-item").map(&:text) ]
      end
    end
end
