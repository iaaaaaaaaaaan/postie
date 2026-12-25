require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"
require "test_helpers/sender_streams"
require "test_helpers/slack_test_helper"

class MessageHistoryTest < ApplicationSystemTestCase
  include DesignAudit, LivePageTestHelper, SenderStreams, SlackTestHelper

  LONG_NAME = "billing" * 20
  ISSUES = { repository: "acme/billing", token: "github_pat_11ACMEsecret00" }
  BUCKET = { bucket_url: "https://acme-events.s3.us-east-1.amazonaws.com", access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "secret/Access+key" }

  setup do
    Event.delete_all
    Event.insert! pushed(by: "octocat")
  end

  teardown { stop_emulating }

  test "an earlier version comes back as a draft, and only a save changes the connection" do
    connection = connect_as users(:two), "Pushed by ", { path: "body.pusher.name" }
    save_as users(:one), connection, "Someone pushed"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_preview "Someone pushed"
    find("summary", text: "History 1 earlier version").click
    assert_equal [ [ "one@example.com changed the message", "Saved" ], [ "two@example.com saved it", "Use this version" ] ], versions_shown

    find(".flow-gap", text: "Someone pushed").send_keys " a commit"
    assert_preview "Someone pushed a commit"
    top = -> { evaluate_script("document.querySelector('.editor-panes').getBoundingClientRect().top + scrollY") }
    places = -> { [ top.call, all(".history-version").map { it.rect.height } ] }
    before = places.call
    within(".history-version:last-child") { click_on "Use this version" }
    assert_preview "Pushed by octocat"
    assert_text "The connection changes when you save."
    assert_equal before, places.call, "words that come and go by themselves move what a person presses next"
    assert_equal sending("Someone pushed"), connection.reload.transform

    click_on "Back to your draft"
    assert_preview "Someone pushed a commit"
    assert_no_button "Back to your draft"
    assert_selector ".editor-notice.visually-hidden[role=status]", text: "Your draft is back.", visible: :all

    within(".history-version:last-child") { click_on "Use this version" }
    assert_preview "Pushed by octocat"
    click_on "Save"
    assert_text "Updated github to deploys."

    assert_equal sending("Pushed by ", { path: "body.pusher.name" }), connection.reload.transform
    assert_equal [ users(:one), users(:one), users(:two) ], connection.versions.map(&:user)
    visit edit_connection_path(connection)
    find("summary", text: "History 2 earlier versions").click
    assert_equal [ "Saved" ], all(".history-version:first-child .badge").map(&:text)
  end

  test "a draft that the browser brought back gives way to a version, and comes back" do
    connection = connect_as users(:one), "Someone pushed"
    save_as users(:one), connection, "Somebody pushed"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap", text: "Somebody pushed").send_keys " a commit"
    leave_and_go_back
    assert_preview "Somebody pushed a commit"
    use_version 2
    assert_preview "Someone pushed"
    assert_button "Back to your draft"
    leave_and_go_back
    assert_preview "Someone pushed"
    assert_selector ".history-version:last-child", text: "In the draft"
    click_on "Back to your draft"
    assert_preview "Somebody pushed a commit"
    assert_no_button "Back to your draft"

    visit new_connection_path
    find(".flow-gap", match: :first).send_keys "Mine: "
    leave_and_go_back
    assert_preview(/\AMine: /)
  end

  test "every draft that gave way comes back" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    save_as users(:one), connection, "Third"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap", text: "Third").send_keys " draft"
    use_version 2
    find(".flow-gap", text: "Second").send_keys " draft"
    use_version 3
    assert_preview "First"
    assert_text "2 earlier drafts are still here."

    [ "Second draft", "Third draft", "Second draft" ].each do |draft|
      click_on "Back to your draft"
      assert_preview draft
      assert_text "What you had before is still here."
    end
  end

  test "a version that someone else saves shows up in the history that a person has open, and their draft stays" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("summary", text: "History 1 earlier version").click
    save_as users(:two), connection, "Third"
    assert_selector "summary", text: "History 2 earlier versions", wait: CATCH_UP
    assert_equal [ "Saved, Use this version", "In the draft", "Use this version" ], versions_shown.map(&:last)

    find(".flow-gap", text: "Second").send_keys " draft", :left
    save_as users(:two), connection, "Fourth"
    assert_selector "summary", text: "History 3 earlier versions", wait: CATCH_UP
    assert_equal [ "two@example.com changed the message", "Saved, Use this version" ], versions_shown.first
    send_keys "ef"
    assert_preview "Second drafeft"
    use_version 1
    assert_preview "Fourth"
    click_on "Back to your draft"
    assert_preview "Second drafeft"
  end

  test "a person sees one history, also when the page has a comment around each view, as in development" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    sign_in_as users(:one)

    with_annotated_views do
      visit edit_connection_path(connection)
      read_again
      assert_selector "summary", text: "History 1 earlier version", count: 1
    end
  end

  test "code that a person wrote stays behind the steps, and comes back" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    click_on "JavaScript"
    fill_in "JavaScript", with: "return { text: 'By hand' }"
    assert_preview "By hand"
    click_on "Visual"
    assert_text "Code does not turn back into steps, so these are as you left them."
    use_version 2
    assert_preview "First"
    click_on "Back to your draft"
    assert_preview "Second"
    leave_and_go_back
    click_on "JavaScript"
    assert_preview "By hand"

    click_on "Visual"
    find(".flow-gap", text: "Second").send_keys " draft"
    click_on "JavaScript"
    assert_text "Your own code is still here, under Back to your draft."
    assert_preview "Second draft"
    click_on "Back to your draft"
    assert_field "JavaScript", with: "return { text: 'By hand' }"
    assert_preview "By hand"
  end

  test "code that only postie wrote is no draft" do
    connection = connect_as users(:one), "First"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    click_on "JavaScript"
    click_on "Visual"
    find(".flow-gap", text: "First").send_keys " draft"
    click_on "JavaScript"
    assert_preview "First draft"
    assert_no_button "Back to your draft"
  end

  test "a version that was made for another kind of destination says so, and gives what this kind can take" do
    connection = connect_as users(:one), "Pushed by ", { path: "body.pusher.name" }
    connection.update!(transform: sending("Pushed ").tap { it["steps"][0]["fields"]["text"] << { "t" => "token", "token" => "here" } << { "t" => "text", "text" => " by someone" } })
    connection.update!(transform: { mode: "javascript", code: "return { text: `${slack.link('', slack.text(body.pusher.name))} ${slack.date('today')}` }" })
    discord = Destination::Discord.create!(name: "chat", webhook_url: "https://discord.com/api/webhooks/1/secret")
    connection.update!(destination: discord, transform: Transform.starter("discord"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("summary", text: "History").click
    within ".history-version:last-child" do
      assert_text "Made for Slack"
      click_on "Use this version"
    end
    assert_text "This version was made for Slack. The draft has what Discord can take of it."
    assert_preview "Pushed by octocat"
    within(".history-version:nth-child(2)") { click_on "Use this version" }
    assert_text "This version was made for Slack. Its code may have to return something else here."
    assert_field "JavaScript", with: "return { text: `${discord.link('', discord.text(body.pusher.name))} ${discord.date('today')}` }"
    assert_preview "octocat today"
    within(".history-version:nth-child(3)") { click_on "Use this version" }
    assert_text "This version was made for Slack. Discord has no @here, so the draft goes without."
    assert_equal [ { "t" => "text", "text" => "Pushed by someone" } ], draft["steps"][0]["fields"]["text"]

    select "deploys", from: "Destination"
    assert_no_text "Made for Slack"
    assert_text "Made for Discord"
  end

  test "a version of any kind of destination, in steps or in code, works for any other" do
    kinds = { "slack" => {}, "http" => { url: "https://api.example.com" }, "mail" => { address: "ana@example.com" }, "telegram" => { bot_token: "1234:#{"a" * 35}", chat_id: "-1001234567890" },
      "discord" => { webhook_url: "https://discord.com/api/webhooks/1/secret" }, "github_issues" => ISSUES, "s3" => BUCKET, "mattermost" => { webhook_url: "https://chat.example.com/hooks/secret" } }
    destinations = kinds.except("slack").map { |kind, config| Destination.find_kind(kind).create!(name: kind, **config) }
    connection = connect_as users(:one), "By ", { path: "body.pusher.name" }
    destinations.each { |destination| connection.update!(destination:, transform: Transform.starter(destination.kind)) }
    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${mattermost.person(body.pusher.name)}` }" })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("summary", text: "History").click
    destinations.map(&:name).push("deploys").each do |name|
      select name, from: "Destination"
      kind = Destination.find_by!(name:).kind
      connection.versions.each_with_index do |version, n|
        row = all(".history-version")[n]
        next if row.has_no_button?("Use this version", wait: 0)
        # By keyboard, since the result of the one before can still come and move the button from under the mouse.
        row.find_button("Use this version").send_keys :enter
        assert_selector ".history-version:nth-child(#{n + 1}) button", visible: :hidden

        assert_nil Transform.validate(draft, kind), "#{version.kind} in #{kind}"
        assert_equal version.transform, draft if version.kind == kind
        assert_equal version.transform["mode"], draft["mode"]
      end
    end
  end

  {
    "github_issues" => [ ISSUES, { title: "body.action", body: "body.sender.login", labels: "body.repository.name", key: "body.sender.login" } ],
    "s3" => [ BUCKET, { body: "body.repository.full_name", key: "body.sender.login" } ]
  }.each do |kind, (config, fields)|
    test "a message to #{kind} has its history, its draft after Back and the new place of a lost field in each of its fields" do
      flow = ->(values) { { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "send", "fields" => values.transform_values { [ { "t" => "value", "value" => { "path" => it, "fns" => [] } } ] }.stringify_keys } ] } }
      connection = travel_to(1.week.ago) { Connection.create!(source: sources(:github), destination: Destination.find_kind(kind).create!(name: "records", **config), transform: flow.call(body: "body.repository.full_name")) }
      travel_to(6.days.ago) { connection.update!(transform: flow.call(fields)) }
      lose_sender
      moved = flow.call(fields.transform_values { it.sub("sender", "actor") })
      sign_in_as users(:one)

      visit edit_connection_path(connection)
      assert_text(/have come without sender.login, and with actor.login instead. This message reads sender.login, and has not missed it yet./)
      click_on "Use actor.login instead"
      assert_equal moved, draft
      leave_and_go_back
      assert_equal moved, draft

      use_version 2
      assert_equal connection.versions.last.transform, draft
      click_on "Back to your draft"
      assert_equal moved, draft
      click_on "Save"
      assert_text "Updated github to records."
      assert_equal moved, connection.reload.transform
      assert_predicate connection.lost_fields.sole, :settled?
    end
  end

  test "the keyboard goes on from the message after Got it, at any width" do
    travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
    lose_sender
    sign_in_as users(:one)

    { 1440 => "Visual", 320 => "Output" }.each do |width, name|
      LostField.update_all(closed_at: nil)
      emulate(scheme: "light", width:, touch: false)
      visit edit_connection_path(Connection.last)
      click_on "Output" if width == 320
      find_button("Got it").send_keys :enter
      assert_no_text "A field is missing"
      assert_equal name, page.active_element.text
    end
  end

  test "the page of a connection goes on following what others do after Got it" do
    connection = travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
    lose_sender
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again

    click_on "Got it"
    assert_no_text "A field is missing"
    connection.pause

    assert_selector ".page-header", text: /Paused.*Resume/m, wait: CATCH_UP
  end

  test "a field that goes missing while the editor is open shows up above the message, until someone knows of it" do
    connection = travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again
    lose_sender

    assert_text "A field is missing from the events of github", wait: CATCH_UP
    assert_selector ".flow-gap", text: "By"
    click_on "Use actor.login instead"
    read_again
    assert_button "Use actor.login instead", disabled: true
    connection.lost_fields.each(&:close)
    assert_no_text "A field is missing", wait: CATCH_UP
    assert_equal "body.actor.login", draft["steps"][0]["fields"]["text"].find { it["t"] == "value" }.dig("value", "path")
  end

  test "a field that moved is one press away in the draft, and a save settles it" do
    connection = travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
    ids = lose_sender
    ids.last(6).each { |id| Delivery.create!(event_id: id, connection:, status: "delivered") }
    newest = Event.find(ids.last)
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_text "A field is missing from the events of github"
    assert_text(/have come without sender.login, and with actor.login instead. This message reads sender.login, so 6 messages went out with a blank./)
    assert_preview "By"
    find(".flow-gap", text: "By").send_keys "Hello, "
    click_on "Use actor.login instead"
    assert_preview(/By.* #{newest.payload.dig("actor", "login")}/)
    assert_button "Use actor.login instead", disabled: true
    assert_text "The draft reads actor.login now."
    assert_text "Some of these events are from before actor.login, so they say nothing about the next ones."

    click_on "Save"
    assert_text "Updated github to deploys."
    sources(:github).receive Webhook.new(body: newest.payload.merge("actor" => { "login" => "newcomer" }).to_json, headers: newest.headers)
    visit edit_connection_path(connection)
    assert_text "This message no longer misses it."
    assert_preview(/By.* newcomer/)
    click_on "Got it"
    assert_no_text "A field is missing"
    visit edit_connection_path(connection)
    assert_preview(/By.* newcomer/)
    assert_no_text "A field is missing"
  end

  test "the wire says that a field is gone without a reload, and leads to the corrected draft, in JavaScript too" do
    connection = travel_to(1.week.ago) { connect_as users(:one), "Hello" }
    travel_to(6.days.ago) { connection.update!(transform: { mode: "javascript", code: "return { text: `By ${body.sender.login}` }" }) }
    sign_in_as users(:one)
    assert_selector "h2", text: "The wire"
    newest = Event.find(lose_sender.last)

    assert_text "The message to deploys reads sender.login, and has not missed it yet.", wait: CATCH_UP
    assert_selector ".shell-alarm", text: /1\s+field gone/
    click_on "Use actor.login instead"
    assert_field "JavaScript", with: "return { text: `By ${body.actor.login}` }"
    assert_preview "By #{newest.payload.dig("actor", "login")}"
    assert_equal "return { text: `By ${body.sender.login}` }", connection.reload.transform["code"]

    click_on "Save"
    assert_text "Updated github to deploys.", wait: CATCH_UP
    click_on "The wire"
    assert_text "The message to deploys no longer misses it."
    assert_no_selector ".shell-alarm"
    click_on "Got it"
    assert_no_text "no longer misses it"
    assert_current_path root_path
  end

  test "the fix keeps the steps and the code, whichever of them shows" do
    connection = travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
    newest = Event.find(lose_sender.last)
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap", text: "By").send_keys "Hello, "
    click_on "JavaScript"
    click_on "Use actor.login instead"
    assert_preview(/Hello, .*#{newest.payload.dig("actor", "login")}/)
    click_on "Visual"
    assert_preview(/Hello, .*#{newest.payload.dig("actor", "login")}/)
    assert_equal "body.actor.login", draft["steps"][0]["fields"]["text"].find { it["t"] == "value" }.dig("value", "path")

    visit edit_connection_path(connection)
    click_on "JavaScript"
    fill_in "JavaScript", with: "return { text: `By hand: ${body.sender.login}` }"
    click_on "Visual"
    find(".flow-gap", text: "By").send_keys "Hello, "
    click_on "Use actor.login instead"
    assert_preview(/Hello, .*#{newest.payload.dig("actor", "login")}/)
    click_on "JavaScript"
    click_on "Back to your draft"
    assert_field "JavaScript", with: "return { text: `By hand: ${body.actor.login}` }"
  end

  test "a save that postie refuses keeps the drafts" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap", text: "Second").send_keys " draft"
    use_version 2
    click_on "JavaScript"
    fill_in "JavaScript", with: "return {"
    click_on "Save"
    assert_text "postie cannot save this flow"
    assert_field "JavaScript", with: "return {"
    click_on "Visual"
    assert_preview "First"
    click_on "Back to your draft"
    assert_preview "Second draft"

    click_on "Save"
    assert_text "Updated github to deploys."
    visit edit_connection_path(connection)
    assert_preview "Second draft"
    assert_no_button "Back to your draft"
  end

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the history and a lost field #{label} meet the design criteria" do
      users(:two).update!(email_address: "#{LONG_NAME}@example.com")
      sources(:github).update!(name: LONG_NAME)
      connection = travel_to(1.week.ago) { connect_as users(:one), "By ", { path: "body.sender.login" } }
      save_as users(:two), connection, "By ", { path: "body.sender.login" }, " in ", { path: "body.repository.full_name" }
      connection.update!(destination: Destination::Discord.create!(name: "chat", webhook_url: "https://discord.com/api/webhooks/1/secret"), transform: sending("By ", { path: "body.sender.login" }))
      lose_sender
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit edit_connection_path(connection)
      find(".flow-gap", text: "By").send_keys "Hello, "
      find("summary", text: "History").click
      assert_selector ".history-version:first-child", obscured: false
      within(".history-version:last-child") { click_on "Use this version" }
      assert_button "Back to your draft"
      assert_no_selector ".editor-notice", wait: 10 # It goes by itself, and axe cannot read what is under it.
      assert_design "history and lost field #{label}", lacking: [ *("controls" if width < 900), "scroll regions" ]

      connect_as users(:one), "About ", { path: "body.repository.full_name" }
      connection.source.connections.last.lost_fields.create!(connection.lost_fields.sole.attributes.slice("read_as", "since", "last_had_id", "last_event_id", "topics").merge(path: "body.#{LONG_NAME}"))
      visit root_path
      assert_link "Open the message"
      assert_design "a lost field on the wire #{label}", lacking: [ "scroll regions" ]
    end
  end

  private
    # A sender that calls the sender an actor since its last events.
    def lose_sender
      stream_to(sources(:github), :github, 60, random: Random.new(1)) { |payload, n| n < 54 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }
        .tap { Shape::Judge.new(sources(:github)).judge }
    end

    def pushed(by:)
      { source_id: sources(:github).id, headers: { "x-github-event" => "push" }, body: { pusher: { name: by } }.to_json, created_at: 1.minute.ago, updated_at: 1.minute.ago }
    end

    def connect_as(user, *parts)
      Current.set(session: user.sessions.create!) { Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending(*parts)) }
    end

    def save_as(user, connection, *parts)
      Current.set(session: user.sessions.create!) { connection.update!(transform: sending(*parts)) }
    end

    def with_annotated_views
      ActionView::Base.annotate_rendered_view_with_filenames = true
      ActionView::LookupContext::DetailsKey.clear
      yield
    ensure
      ActionView::Base.annotate_rendered_view_with_filenames = false
      ActionView::LookupContext::DetailsKey.clear
    end

    def use_version(nth)
      find("summary", text: "History").click unless has_button?("Use this version", wait: 0)
      within(".history-version:nth-child(#{nth})") { click_on "Use this version" }
      assert_text "This version is now the draft."
    end

    def leave_and_go_back
      click_on "Sources"
      assert_selector "h1", text: "Sources"
      go_back
      assert_selector ".editor-pane-header"
    end

    def draft = JSON.parse(find("#connection_transform", visible: :hidden).value)

    def versions_shown
      all(".history-version").map { [ it.find("p", match: :first).text.sub(/, .*/m, ""), it.all(".badge, button").map(&:text).join(", ") ] }
    end

    def assert_preview(text)
      assert_selector ".output-message-body", wait: 10 do |body|
        text === body.text.strip
      end
    end
end
