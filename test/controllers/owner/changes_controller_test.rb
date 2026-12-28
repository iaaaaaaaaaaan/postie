require "test_helper"

class Owner::ChangesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "the owner reads who came to postie or went, and what became of its projects" do
    Current.set(actor: users(:two)) { projects(:main).users.create!(email_address: "luis@example.com") }
    Current.set(actor: users(:one)) { users(:no_password).deactivate }
    sources(:github).update!(name: "website")

    get owner_changes_path
    assert_equal [
      "one@example.com deactivated no-password@example.com",
      "two@example.com added the user luis@example.com"
    ], lines
    assert_select ".changes-foot", "Only you see these: who came to postie or went, and how they sign in."

    Current.set(actor: users(:one)) { Project.create!(name: "Payments") }
    users(:one).memberships.destroy_all # An owner who is in no project reads them too.
    get owner_changes_path
    assert_equal "one@example.com added the project Payments", lines.first
    assert_select ".changes-foot", /and what became of its projects\. All else is in the changes of each project\./
  end

  test "a second line says what the sentence does not" do
    mina = users(:two)
    mina.update!(oidc_issuer: "https://id.example.com", oidc_subject: "mina", password: "a long password")
    mina.update!(email_address: "mina@example.com")

    get owner_changes_path

    assert_equal [
      "one@example.com changed the email address of mina@example.com two@example.com mina@example.com",
      "one@example.com linked SSO to two@example.com Password changed"
    ], css_select(".change-words").map { |words| words.text.squish }
  end

  test "the owner takes back a deactivation there" do
    Current.set(actor: users(:one)) { users(:no_password).deactivate }

    get owner_changes_path
    assert_select ".change form[action=?] button", owner_change_undo_path(Change.last), "Undo"
    post owner_change_undo_path(Change.last)

    assert_redirected_to owner_changes_path
    assert_not users(:no_password).reload.deactivated_at?
  end

  test "older changes are a press away" do
    3.times { |i| User.create!(email_address: "user#{i}@example.com") }

    stub_const(Change, :PAGE, 2) do
      get owner_changes_path
      get css_select("a").find { |link| link.text == "Show older changes" }["href"]
    end

    assert_equal [ "one@example.com added the user user0@example.com" ], lines
  end

  test "the changes of a project do not have them, and the others have no such page" do
    Current.set(actor: users(:one)) { users(:no_password).deactivate }

    get changes_path
    assert_not_includes response.body, "deactivated"
    post change_undo_path(Change.last)
    assert_response :not_found

    sign_in_as users(:two)
    get owner_changes_path
    assert_response :not_found
    post owner_change_undo_path(Change.last)
    assert_response :not_found
    assert users(:no_password).reload.deactivated_at?
  end

  private
    def lines
      css_select(".change-words > p").map { |line| line.text.squish }
    end
end
