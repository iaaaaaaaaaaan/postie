require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/editor_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

# The kinds of destination that take a message: their setup, the editor with each of them, threads and mentions.
class ChatsTest < ApplicationSystemTestCase
  include DesignAudit
  include EditorTestHelper
  include EndpointTestHelper
  include QueueTestHelper

  LONG_NAME = "billing" * 20
  LONG_TITLE = "Fix <!here> @everyone *all* of it " * 8

  setup do
    users(:one).handles.create!(kind: "github", name: "mina")
    { "google_chat" => "107394625510", "discord" => "80351110224678912", "slack" => "U04MINAPRK" }.each { |kind, name| users(:one).handles.create!(kind:, name:) }
  end

  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the setup of each kind and the handles of a person #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      without_mail do
        %w[ telegram matrix mail ].each do |kind|
          visit new_destination_path(kind:)
          assert_field "Name"
          assert_design "new #{kind} destination #{label}", lacking: [ "scroll regions" ]
        end
      end

      visit users_path
      assert_text "No handles yet, so a message cannot mention them."
      assert_design "users #{label}, with handles", lacking: [ "controls", "scroll regions" ]
      edit_handles_of users(:one)
      fill_in "Discord user ID", with: "mina"
      click_on "Save handles"
      assert_selector ".field-error", count: 1
      assert_design "handles #{label}, with an error", lacking: [ "scroll regions" ]
    end

    test "the editor of a chat and of a mail #{label} meets the design criteria" do
      record pull_request("opened", 45, "jun"), pull_request("closed", 45, "mina")
      google_chat "#{start_endpoint.url}/v1/spaces/a/messages?key=b&token=c"
      teams = Destination::Teams.create!(name: "ops", webhook_url: "#{start_endpoint.url}/workflows/a")
      mail = Destination::Mail.create!(name: LONG_NAME, address: "#{"team" * 10}@example.com")
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit new_connection_path
      join_ends width, source: "github", destination: "eng"
      mention "jun", event: 1, width: width
      select "number matches (45 here)", from: "Same thread when"
      assert_design "chat editor #{label}", lacking: [ "scroll regions" ]
      show_pane "Output", width
      assert_text "jun, so it stays plain text."
      find(".editor-event", match: :first, visible: :all).execute_script("this.click()")
      assert_text "This event replies in its thread"
      assert_design "chat editor #{label}, Output with a thread", lacking: [ "scroll regions" ]

      join_ends width, destination: teams.name
      assert_text "a follow-up has nothing to reply to"
      add_field "title", "pull_request.title"
      assert_design "Teams editor #{label}", lacking: [ *("controls" if width < 900), "scroll regions" ]

      without_mail { visit new_connection_path }
      join_ends width, source: "github", destination: mail.name
      show_pane "Output", width
      assert_text "postie cannot send mail yet."
      assert_selector ".output-subject"
      check "Bundle a burst"
      assert_text "Below: how that message looks."
      assert_design "mail editor #{label}, Output while mail is off", lacking: [ "scroll regions" ]
    end
  end

  test "a burst for a chat or a mailbox is one message, outside of every thread" do
    record pull_request("opened", 45, "jun"), pull_request("closed", 46, "mina")
    google_chat "#{start_endpoint.url}/v1/spaces/a/messages?key=b&token=c"
    Destination::Mail.create!(name: "team", address: "team@example.com")
    sign_in_as users(:one)

    visit new_connection_path
    select "eng", from: "Destination"
    select "github", from: "Source"
    mention "mina"
    check "Bundle a burst"
    assert_text "go to eng one by one. Any more wait until that time is over, and then go together as one message that lists up to 10 of them. Below: how that message looks."
    select "number matches (46 here)", from: "Same thread when"
    assert_text "That message joins no thread. Below: how that message looks."
    within(".bursts") do
      assert_selector ".output-message-body", text: /\A3 events from github in 1 min:\n• push by.*\n• pull_request by .*jun.*\n• pull_request by .*\z/
      assert_selector ".output-mention", exact_text: "@mina", count: 1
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

  test "a follow-up joins the thread of the first message, and a mention reaches its person" do
    record pull_request("opened", 45, "jun"), pull_request("closed", 46, "mina"), pull_request("closed", 45, "mina")
    endpoint = start_endpoint { [ 200, {}, [ { thread: { name: "spaces/a/threads/b" } }.to_json ] ] }
    google_chat "#{endpoint.url}/v1/spaces/a/messages?key=b&token=c"
    sign_in_as users(:one)

    visit new_connection_path
    select "eng", from: "Destination"
    select "github", from: "Source"
    assert_no_text "replies in its thread"
    mention "mina"
    assert_selector ".flow-pill", text: "@mina"
    select "number matches (45 here)", from: "Same thread when"
    assert_text "The first message for 45, from event ##{sources(:github).events.order(:id).second.id}"
    select "deploys", from: "Destination"
    assert_text "a follow-up has nothing to reply to"
    select "eng", from: "Destination"
    assert_select "Same thread when", selected: "number matches (45 here)"
    assert_selector ".output-reply .output-mention", exact_text: "@mina"
    assert_selector ".output-payload", text: 'by <chat-user data-user=\"users/107394625510\">'
    click_on "Create connection"
    assert_text "github is connected to eng"

    visit connections_path
    click_on "github to eng"
    assert_select "Same thread when", selected: "number matches (45 here)"
    find(".editor-event", text: "##{sources(:github).events.order(:id).second.id} ").click
    assert_selector ".output-warnings", text: "Nobody in Users has the GitHub login jun, so it stays plain text."
    assert_text "The first message for 45. The next ones go in its thread."
    click_on "JavaScript"
    assert_field "JavaScript", with: /googleChat\.person\(body\?\.sender\?\.login\)/
    assert_selector ".output-warnings", text: "GitHub login jun"

    freeze_time # They go a second apart, and the helper of the queue moves the clock on.
    perform_enqueued_jobs { post_pull_requests [ "opened", 47 ], [ "opened", 48 ], [ "closed", 47 ] }
    keys = Array.new(3) { JSON.parse(endpoint.requests.pop(true).body).dig("thread", "threadKey") }
    assert_equal [ true, false ], [ keys.first == keys.last, keys.first == keys.second ]
  end

  test "a flow moved to another kind keeps its message, and the code that a person wrote goes along" do
    record pull_request("closed", 44, "mina" * 500), pull_request("closed", 45, "mina")
    Destination::Discord.create!(name: "alerts", webhook_url: "https://discord.com/api/webhooks/1/a")
    Destination::Teams.create!(name: "ops", webhook_url: "https://example.com/workflows/a")
    Destination::Mail.create!(name: "team", address: "team@example.com")
    sign_in_as users(:one)

    visit new_connection_path
    select "team", from: "Destination"
    select "github", from: "Source"
    add_field "subject", "pull_request.title"
    assert_selector ".output-subject", exact_text: LONG_TITLE.squish.truncate(200, omission: "…")
    mention = "pull_request by mina in acme/site"
    assert_selector ".output-message-body", text: mention

    select "ops", from: "Destination"
    assert_selector ".output-message-body strong", text: LONG_TITLE.squish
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
    fill_in "JavaScript", with: 'return { text: `See slack.com, ${slack.person("mina")}` }'
    assert_selector ".output-mention", exact_text: "@mina"
    select "alerts", from: "Destination"
    assert_field "JavaScript", with: 'return { text: `See slack.com, ${discord.person("mina")}` }'
    assert_selector ".output-payload", text: "See slack.com, <@80351110224678912>"
  end

  test "a name that could be two people mentions neither, and the editor says who they are" do
    users(:two).handles.create!(kind: "mattermost", name: "mina")
    sources(:github).events.create!(headers: { "content-type" => "application/json" }, body: pull_request("closed", 45, "mina").to_json)
    record pull_request("closed", 46, "mina")
    sign_in_as users(:one)

    visit new_connection_path
    select "github", from: "Source"
    mention "mina"
    assert_selector ".output-mention", exact_text: "@mina"
    assert_selector ".flow-pill-text", exact_text: "@mina"
    all(".editor-event", minimum: 2)[1].click
    assert_selector ".output-warnings", text: /mina is the .* and the .*, so it stays plain text\./
    assert_selector ".flow-pill-text", exact_text: "mina"
    assert_no_selector ".output-mention"
  end

  test "a flow that moves to a kind without @here says so, and has it again on the way back" do
    record pull_request("closed", 45, "mina")
    Destination::Discord.create!(name: "alerts", webhook_url: "https://discord.com/api/webhooks/1/a")
    sign_in_as users(:one)

    visit new_connection_path
    select "deploys", from: "Destination"
    select "github", from: "Source"
    click_on "Insert a mention"
    find("[data-token=here]").click
    assert_selector ".output-payload", text: "<!here>"
    select "alerts", from: "Destination"
    assert_selector ".editor-notice", exact_text: "Discord has no @here, so the message goes without. Switch back to Slack and it is there again."
    assert_no_selector ".flow-token"
    select "deploys", from: "Destination"
    assert_selector ".flow-token", text: "@here"
    assert_no_selector ".editor-notice", text: "no @here", wait: 0 # It goes by itself.

    click_on "JavaScript"
    select "alerts", from: "Destination"
    assert_selector ".editor-notice", text: "Discord has no @here"
  end

  test "the title over a payload keeps its words whole" do
    record pull_request("closed", 45, "mina")
    Destination::Telegram.create!(name: "on call", bot_token: "123456789:AA#{"secret" * 6}", chat_id: "42")
    sign_in_as users(:one)

    [ 320, 1440 ].each do |width|
      emulate(scheme: "light", width:, touch: false)
      visit new_connection_path
      join_ends width, source: "github", destination: "on call"
      show_pane "Output", width
      title = find(".output-title", text: /payload/i)
      lines = title.evaluate_script("(() => { const range = document.createRange(); range.selectNodeContents(this.firstChild); return range.getClientRects().length })()")

      assert_equal 1, lines, "Payload at #{width}px"
    end
  end

  test "a person gives a colleague a handle" do
    sign_in_as users(:one)
    click_on "Users"
    edit_handles_of users(:two)
    fill_in "GitHub login", with: "@mina"
    click_on "Save handles"
    assert_text "GitHub login belongs to another person"
    fill_in "GitHub login", with: "@jun"
    click_on "Save handles"
    assert_text "Saved the handles of two@example.com."
    assert_selector ".list-item", text: /two@example\.com.*GitHub login\s+jun/m
  end

  private
    def google_chat(webhook_url) = Destination::GoogleChat.create!(name: "eng", webhook_url:)

    def pull_request(action, number, login)
      { action:, number:, pull_request: { title: LONG_TITLE, html_url: "https://example.com/#{number}" }, sender: { login: }, repository: { full_name: "acme/site" } }
    end

    def record(*bodies)
      bodies.each { |body| sources(:github).events.create!(headers: { "content-type" => "application/json", "x-github-event" => "pull_request" }, body: body.to_json) }
    end

    def post_pull_requests(*all)
      all.each { |action, number| record pull_request(action, number, "mina") }
    end

    def edit_handles_of(user)
      find("summary[title='Actions for #{user.name}']").click
      click_on "Edit handles"
    end

    def mention(login, event: 0, width: 1440)
      show_pane "Input", width
      all(".editor-event", minimum: event + 1)[event].click
      show_pane "Transform", width
      find(".flow-pill", exact_text: login).click
      find(".menu-item", text: "Mention in chat").click
      send_keys :escape
    end

    def add_field(part, path)
      click_on "Add a field to the #{part}"
      fill_in "Search fields", with: path
      find(".menu-item", text: path, match: :first).click
    end
end
