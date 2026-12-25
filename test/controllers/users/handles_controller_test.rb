require "test_helper"

class Users::HandlesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "the form has a field for every kind, with what is saved" do
    users(:two).handles.create!(kind: "github", name: "jun")

    get edit_user_handles_path(users(:two))

    assert_select ".field-label", text: "GitHub login"
    assert_select "form[action=?] [name=_method][value=patch]", user_handles_path(users(:two))
    assert_equal Handle.kinds.values.map(&:label), css_select(".field-label").map(&:text)
    assert_equal [ "jun", *[ nil ] * 6 ], css_select("input[type=text]").map { it["value"] }
  end

  test "the form names the person by name with the email address under it, and its notice apart from others" do
    users(:two).update!(full_name: "Grace Hopper")
    users(:deactivated).update!(full_name: "one@example.com")

    get edit_user_handles_path(users(:two))
    assert_select "main", /Handles of Grace Hopper\s+two@example\.com\s+A message mentions this person/

    get edit_user_handles_path(users(:no_password))
    assert_select "main", /Handles of no-password@example\.com\s+A message mentions this person/

    patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { kind: "github", name: "grace" } } } }
    assert_equal "Saved the handles of Grace Hopper (two@example.com).", flash[:notice]

    patch user_handles_path(users(:deactivated)), params: { user: { handles_attributes: { "0" => { kind: "github", name: "kate" } } } }
    assert_equal "Saved the handles of one@example.com (deactivated@example.com).", flash[:notice]
  end

  test "a person gets handles, and an empty field takes one away" do
    users(:two).handles.create!(kind: "github", name: "jun")

    patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { kind: "github", name: " " }, "1" => { kind: "slack", name: " @U05JUNSEO1 " }, "2" => { kind: "discord", name: "" } } } }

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

    assert_redirected_to users_path
    assert_equal [ "mina", users(:one) ], handle.reload.then { [ it.name, it.user ] }
    assert_equal [ "jun" ], users(:two).handles.pluck(:name)
  end

  test "two tabs that both opened before there was a handle save one after the other" do
    [ "U111AAA", "U222BBB" ].each do |name|
      patch user_handles_path(users(:two)), params: { user: { handles_attributes: { "0" => { kind: "slack", name: } } } }

      assert_redirected_to users_path
      assert_equal [ name ], users(:two).handles.pluck(:name)
    end
  end

  test "a form that stayed open while another tab saved changes what is there now" do
    users(:two).handles.create!(kind: "github", name: "jun")
    get edit_user_handles_path(users(:two))
    open_form = css_select(".panel-narrow form input[name^='user[']").to_h { [ it["name"], it["value"].to_s ] }
    save = ->(**names) { patch user_handles_path(users(:two)), params: Rack::Utils.parse_nested_query({ **open_form, **names.to_h { |kind, name| [ open_form.key(kind.to_s).sub("[kind]", "[name]"), name ] } }.to_query) }

    save.(github: "", slack: "U111AAA")
    assert_equal [ [ "slack", "U111AAA" ] ], users(:two).handles.pluck(:kind, :name)
    save.(github: "jun-kim", slack: "U222BBB")

    assert_redirected_to users_path
    assert_equal({ "github" => "jun-kim", "slack" => "U222BBB" }, users(:two).handles.pluck(:kind, :name).to_h)
  end
end
