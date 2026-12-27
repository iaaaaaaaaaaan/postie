require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/editor_test_helper"

# The chats: their setup, the editor with each of them, and mentions.
class ChatsTest < ApplicationSystemTestCase
  include DesignAudit
  include EditorTestHelper

  LONG_TITLE = "Fix <!here> @everyone *all* of it " * 8

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the setup of a chat and the list of users #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit new_destination_path(kind: "discord")
      assert_field "Name"
      assert_design "new discord destination #{label}"

      visit users_path
      assert_text "deactivated@example.com"
      assert_design "users #{label}"
    end

    test "the editor of a chat #{label} meets the design criteria" do
      record pull_request("opened", 45, "jun"), pull_request("closed", 45, "mina")
      discord "eng"
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit new_connection_path
      join_ends width, destination: "eng"
      show_pane "Transform", width
      assert_text "Send to Discord"
      mention "80351110224678912"
      assert_design "chat editor #{label}"
      show_pane "Output", width
      assert_selector ".output-mention"
      assert_design "chat editor #{label}, Output with a mention"
    end
  end

  test "a person types the ID of whom a message mentions, and another kind of chat goes without" do
    record pull_request("opened", 45, "jun")
    discord "eng"
    sign_in_as users(:one)

    visit new_connection_path
    mention "mina"
    assert_selector ".field-error", exact_text: "This is not a Slack ID. It starts with U, W or S, like U04MINAPRK."
    fill_in "Slack ID", with: " S0614TZR7 "
    send_keys :enter
    assert_selector ".flow-pill", exact_text: "@S0614TZR7"
    send_keys "and "
    mention "U04MINAPRK"
    assert_equal [ "@S0614TZR7", "@U04MINAPRK" ], all(".output-mention", count: 2).map(&:text)
    assert_selector ".output-payload", text: "<!subteam^S0614TZR7> and <@U04MINAPRK>"

    select "eng", from: "Destination"
    assert_text "Discord has no @S0614TZR7 and no @U04MINAPRK, so the message goes without. Choose the destination from before, and it is there again."
    assert_no_selector ".flow-pill", text: "@"
    assert_selector "[popover][aria-label='Insert a mention']", count: 1, visible: :all
    mention "80351110224678912"
    assert_selector ".output-payload", text: "<@80351110224678912>"
    assert_selector ".output-mention", exact_text: "@80351110224678912"

    click_on "Create connection"
    assert_text "github is connected to eng"
  end

  private
    def discord(name) = Destination::Discord.create!(name:, webhook_url: "https://discord.com/api/webhooks/1/a")

    def pull_request(action, number, login)
      { action:, number:, pull_request: { number:, title: LONG_TITLE, html_url: "https://example.com/#{number}" }, sender: { login: }, repository: { full_name: "acme/site" } }
    end

    def record(*bodies)
      bodies.each { |body| sources(:github).receive(Webhook.new(headers: { "content-type" => "application/json", "x-github-event" => "pull_request" }, body: body.to_json)) }
    end

    def mention(id)
      click_on "Insert a mention"
      find(".flow-id input").set id
      click_on "Insert", exact: true
    end
end
