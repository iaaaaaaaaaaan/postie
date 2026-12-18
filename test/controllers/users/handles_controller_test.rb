require "test_helper"

class Users::HandlesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "the form has a field for every kind, with what is saved" do
    users(:two).handles.create!(kind: "github", name: "jun")

    get edit_user_handles_path(users(:two))

    assert_select ".field-label", text: "GitHub login"
    assert_equal Handle.kinds.values.map(&:label), css_select(".field-label").map(&:text)
    assert_equal [ "jun", *[ nil ] * 6 ], css_select("input[type=text]").map { it["value"] }
  end

  test "a person gets handles, and an empty field takes one away" do
    github = users(:two).handles.create!(kind: "github", name: "jun")

    patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { id: github.id, kind: "github", name: " " }, "1" => { kind: "slack", name: " @U05JUNSEO1 " }, "2" => { kind: "discord", name: "" } } } }

    assert_redirected_to users_path
    assert_equal [ [ "slack", "U05JUNSEO1" ] ], users(:two).handles.reload.pluck(:kind, :name)
    follow_redirect!
    assert_select ".list-facts", text: /Slack member ID\s+U05JUNSEO1/
    assert_select ".list-facts", text: "No handles yet, so a message cannot mention them.", count: User.count - 1
  end

  test "a wrong handle keeps the form as it was, with the reason under its field" do
    users(:one).handles.create!(kind: "github", name: "mina")

    patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { kind: "github", name: "Mina" }, "1" => { kind: "discord", name: "jun#1234" } } } }

    assert_response :unprocessable_content
    assert_equal [ "GitHub login belongs to another person", "Discord user ID is 15 to 20 digits" ], css_select(".field-error").map { it.text.strip }
    assert_equal [ "Mina", "jun#1234" ], css_select("input[type=text]").filter_map { it["value"] }
    assert_empty users(:two).handles.reload
  end

  test "a handle of someone else cannot be changed through this form" do
    handle = users(:one).handles.create!(kind: "github", name: "mina")

    patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { id: handle.id, kind: "github", name: "jun" } } } }

    assert_response :not_found
    assert_equal "mina", handle.reload.name
  end
end
