require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/editor_test_helper"

# The kinds of destination that take a message: their setup, the editor with each of them, bursts and mentions.
class ChatsTest < ApplicationSystemTestCase
  include DesignAudit
  include EditorTestHelper

  LONG_NAME = "billing" * 20
  LONG_TITLE = "Fix <!here> @everyone *all* of it " * 8

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the setup of each kind and the list of users #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      without_mail do
        %w[ discord mail ].each do |kind|
          visit new_destination_path(kind:)
          assert_field "Name"
          assert_design "new #{kind} destination #{label}"
        end
      end

      visit users_path
      assert_text "deactivated@example.com"
      assert_design "users #{label}"
    end

    test "the editor of a chat and of a mail #{label} meets the design criteria" do
      record pull_request("opened", 45, "jun"), pull_request("closed", 45, "mina")
      discord "eng"
      mail = Destination::Mail.create!(name: LONG_NAME, address: "#{"team" * 10}@example.com")
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit new_connection_path
      join_ends width, source: "github", destination: "eng"
      show_pane "Transform", width
      mention "80351110224678912"
      assert_design "chat editor #{label}"
      show_pane "Output", width
      assert_selector ".output-mention"
      assert_design "chat editor #{label}, Output with a mention"

      without_mail { visit new_connection_path }
      join_ends width, source: "github", destination: mail.name
      show_pane "Transform", width
      add_field "subject", "pull_request.title"
      assert_design "mail editor #{label}"
      show_pane "Output", width
      assert_text "postie cannot send mail yet."
      assert_selector ".output-subject"
      check "Bundle a burst"
      assert_text "Below: how that message looks."
      assert_design "mail editor #{label}, Output while mail is off"
    end
  end

  test "a burst for a chat or a mailbox is one message" do
    record pull_request("opened", 45, "jun"), pull_request("closed", 46, "mina")
    discord "eng"
    Destination::Mail.create!(name: "team", address: "team@example.com")
    sign_in_as users(:one)

    visit new_connection_path
    select "eng", from: "Destination"
    select "github", from: "Source"
    mention "80351110224678912"
    check "Bundle a burst"
    assert_text "go to eng one by one. Any more wait until that time is over, and then go together as one message that lists up to 10 of them. Below: how that message looks."
    within(".bursts") do
      assert_selector ".output-message-body", text: /\A3 events from github in 1 min:\n• push by.*\n• pull_request by .*jun.*\n• pull_request by .*\z/
      assert_selector ".output-mention", exact_text: "@80351110224678912", count: 3
    end

    select "team", from: "Destination"
    within(".bursts") do
      assert_selector ".output-subject", exact_text: "3 events from github in 1 min"
      assert_selector ".output-message-body", text: /\A• push by.*\n• pull_request by jun.*\n• pull_request by mina.*\z/
    end
    click_on "Create connection"
    assert_text "github is connected to team"
    assert_equal 5, Connection.last.bundle_over
  end

  test "a person types the ID of whom a message mentions, in steps and in code, and another kind of chat goes without" do
    record pull_request("opened", 45, "jun")
    discord "eng"
    sign_in_as users(:one)

    visit new_connection_path
    select "deploys", from: "Destination"
    select "github", from: "Source"
    mention "mina"
    assert_selector ".field-error", exact_text: "This is not a Slack ID. It starts with U, W or S, like U04MINAPRK."
    fill_in "Slack ID", with: " S0614TZR7 "
    send_keys :enter
    assert_selector ".flow-token", exact_text: "@S0614TZR7"
    send_keys " and "
    mention "U04MINAPRK"
    assert_equal [ "@S0614TZR7", "@U04MINAPRK" ], all(".output-mention").map(&:text)
    assert_selector ".output-payload", text: "<!subteam^S0614TZR7> and <@U04MINAPRK>"

    select "eng", from: "Destination"
    assert_text "Discord has no @S0614TZR7 and no @U04MINAPRK, so the message goes without. Switch back to Slack and it is there again."
    assert_no_selector ".flow-token"
    find("button[aria-label='Insert a mention']").send_keys :enter
    send_keys "80351110224678912", :enter
    assert_selector ".output-payload", text: "<@80351110224678912>"
    click_on "JavaScript"
    assert_field "JavaScript", with: /\$\{discord\.mention\("80351110224678912"\)\}/
    assert_selector ".output-mention", exact_text: "@80351110224678912"

    click_on "Create connection"
    assert_text "github is connected to eng"
  end

  test "a flow moved to another kind keeps its message, and the code that a person wrote goes along" do
    record pull_request("closed", 44, "mina" * 500), pull_request("closed", 45, "mina")
    discord "alerts"
    Destination::Mail.create!(name: "team", address: "team@example.com")
    sign_in_as users(:one)

    visit new_connection_path
    select "team", from: "Destination"
    select "github", from: "Source"
    add_field "subject", "pull_request.title"
    assert_selector ".output-subject", exact_text: LONG_TITLE.squish.truncate(200, omission: "…")
    mention = "pull_request by mina in acme/site"
    assert_selector ".output-message-body", text: mention

    select "alerts", from: "Destination"
    assert_selector ".output-message-body", text: /\A#{Regexp.escape(LONG_TITLE.squish)}\s+#{mention}\z/
    assert_selector ".output-payload", text: "Fix \\\\<!here> \\\\@everyone \\\\*all\\\\*"
    all(".editor-event", minimum: 2)[1].click
    assert_selector ".output-status", text: /post this to Discord\. Discord takes at most 2,000 characters, so the end is cut\. The whole message has 2,\d{3}\.\z/
    all(".editor-event")[0].click
    select "deploys", from: "Destination"
    assert_selector ".output-payload", text: "Fix &lt;!here&gt; @everyone *all* of it"

    click_on "JavaScript"
    fill_in "JavaScript", with: 'return { text: `See slack.com, ${slack.text("*mina*")}` }'
    assert_selector ".output-payload", text: "See slack.com, *mina*"
    select "alerts", from: "Destination"
    assert_field "JavaScript", with: 'return { text: `See slack.com, ${discord.text("*mina*")}` }'
    assert_selector ".output-payload", text: "See slack.com, \\\\*mina\\\\*"
  end

  private
    def discord(name) = Destination::Discord.create!(name:, webhook_url: "https://discord.com/api/webhooks/1/a")

    def pull_request(action, number, login)
      { action:, number:, pull_request: { title: LONG_TITLE, html_url: "https://example.com/#{number}" }, sender: { login: }, repository: { full_name: "acme/site" } }
    end

    def record(*bodies)
      bodies.each { |body| sources(:github).events.create!(headers: { "content-type" => "application/json", "x-github-event" => "pull_request" }, body: body.to_json) }
    end

    def mention(id)
      click_on "Insert a mention"
      find(".flow-id input").fill_in with: id
      click_on "Insert", exact: true
    end

    def add_field(part, path)
      click_on "Add a field to the #{part}"
      fill_in "Search fields", with: path
      find(".menu-item", text: path, match: :first).click
    end
end
