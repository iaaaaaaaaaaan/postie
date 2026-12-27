require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class MessageHistoryTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit, LivePageTestHelper

  LONG_NAME = "billing" * 20

  setup do
    Event.delete_all
    Event.insert! pushed(by: "octocat")
  end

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

  test "a version that was made for another kind of destination says so, and gives what this kind can take" do
    connection = connect_as users(:one), "Pushed by ", { path: "body.pusher.name" }
    connection.update!(transform: sending("Pushed ").tap { it["steps"][0]["fields"]["text"] << { "t" => "token", "token" => "here" } << { "t" => "text", "text" => " by someone" } })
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
    assert_text "This version was made for Slack. Discord has no @here, so the draft goes without."
    assert_equal [ { "t" => "text", "text" => "Pushed by someone" } ], draft["steps"][0]["fields"]["text"]

    select "deploys", from: "Destination"
    assert_no_text "Made for Slack"
    assert_text "Made for Discord"
  end

  {
    "mail" => [ { address: "team@example.com" }, { text: "body.repository.full_name" }, { subject: "body.sender.login", text: "body.sender.login" } ],
    "http" => [ { url: "https://api.example.com/hooks" }, { body: "body.repository.full_name" }, { body: "body.sender.login" } ]
  }.each do |kind, (config, before, fields)|
    test "a message to #{kind} has its history, and its draft after Back, with each of its fields" do
      flow = ->(values) { { "steps" => [ { "id" => "s1", "type" => "send", "fields" => values.transform_values { [ { "t" => "value", "value" => { "path" => it, "fns" => [] } } ] }.stringify_keys } ] } }
      connection = Connection.create!(source: sources(:github), destination: Destination.find_kind(kind).create!(name: "records", **config), transform: flow.call(before))
      connection.update!(transform: flow.call(fields))
      sign_in_as users(:one)

      visit edit_connection_path(connection)
      find(".flow-gap", match: :first).send_keys "Mine: "
      mine = flow.call(fields)
      mine["steps"][0]["fields"].values.first.unshift("t" => "text", "text" => "Mine: ")
      assert_equal mine, draft
      leave_and_go_back
      assert_equal mine, draft

      use_version 2
      assert_equal flow.call(before), draft
      click_on "Back to your draft"
      assert_equal mine, draft
      click_on "Save"
      assert_text "Updated github to records."
      assert_equal mine, connection.reload.transform
    end
  end

  test "the keyboard goes on from the message after Got it, at any width, also when the events come after that" do
    lose connect_as(users(:one), "By ", { path: "body.sender.login" }), "body.sender.login"
    sign_in_as users(:one)

    { 1440 => [ "region", "Flow" ], 320 => [ "tab", "Output" ] }.each do |width, place|
      LostField.update_all(closed_at: nil)
      emulate(scheme: "light", width:, touch: false)
      come = Queue.new

      as_starts "process_action.action_controller", ->(payload) { come.pop if payload[:controller] == "Sources::EventsController" } do
        visit edit_connection_path(Connection.last)
        click_on "Output" if width == 320
        find_button("Got it").send_keys :enter
        assert_no_text "A field is missing"
        assert_equal place, focused

        come.close
        assert_selector ".editor-event[aria-current=true]", visible: :all
        assert_equal place, focused
      end
    ensure
      come&.close
    end
  end

  test "the page of a connection goes on following what others do after Got it" do
    lose connection = connect_as(users(:one), "By ", { path: "body.sender.login" }), "body.sender.login"
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again

    click_on "Got it"
    assert_no_text "A field is missing"
    connection.pause

    assert_selector ".page-header", text: /Paused.*Resume/m, wait: CATCH_UP
  end

  test "a field that goes missing while the editor is open shows up above the draft, until someone knows of it" do
    connection = connect_as users(:one), "By ", { path: "body.sender.login" }
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    find(".flow-gap", text: "By").send_keys "Hello, "
    read_again

    lose connection, "body.sender.login"
    assert_text "A field is missing from the events of github", wait: CATCH_UP
    connection.lost_fields.each(&:close)
    assert_no_text "A field is missing", wait: CATCH_UP
    assert_selector ".flow-gap", text: /By.*Hello,/
  end

  test "the wire says without a reload that a field is gone, and leads to an event without it, where a person repairs the message" do
    connection = connect_as users(:one), "By ", { path: "body.sender.login" }
    30.times { send_through connection, sender: { login: "octocat" } }
    sign_in_as users(:one)
    assert_selector "h2", text: "The wire"

    3.times { send_through connection, actor: { login: "octocat" } }
    sources(:github).receive Webhook.new(headers: { "x-github-event" => "star" }, body: { sender: { login: "hubot" } }.to_json)
    assert_text "3 messages went out without it.", wait: CATCH_UP
    assert_text "push events have come without sender.login."
    assert_selector ".shell-alarm", text: /1\s+field gone/
    click_on "Open the message"
    assert_preview "By"
    assert_text "push events have come without sender.login."

    all(".flow-gap").last.send_keys :backspace, "somebody"
    assert_preview "By somebody"
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_no_selector ".shell-alarm"
    assert_empty connection.lost_fields
  end

  test "a save that postie refuses keeps the drafts" do
    connection = connect_as users(:one), "First"
    save_as users(:one), connection, "Second"
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap", text: "Second").send_keys " draft"
    use_version 2
    page.execute_script "document.querySelector('#connection_transform').value = '{}'"
    click_on "Save"
    assert_text "postie cannot save this flow"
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
      connection = connect_as users(:one), "By ", { path: "body.sender.login" }
      save_as users(:two), connection, "By ", { path: "body.sender.login" }, " in ", { path: "body.repository.full_name" }
      connection.update!(destination: Destination::Discord.create!(name: "chat", webhook_url: "https://discord.com/api/webhooks/1/secret"), transform: sending("By ", { path: "body.sender.login" }))
      lose connection, "body.sender.login"
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit edit_connection_path(connection)
      find(".flow-gap", text: "By").send_keys "Hello, "
      find("summary", text: "History").click
      assert_selector ".history-version:first-child", obscured: false
      within(".history-version:last-child") { click_on "Use this version" }
      assert_button "Back to your draft"
      assert_no_selector ".editor-notice", wait: 10 # It goes by itself, and axe cannot read what is under it.
      assert_design "history and lost field #{label}"

      connect_as users(:one), "About ", { path: "body.repository.full_name" }
      lose connection.source.connections.last, "body.#{LONG_NAME}"
      visit root_path
      assert_link "Open the message"
      assert_design "a lost field on the wire #{label}"
    end
  end

  private
    # A push whose message went out.
    def send_through(connection, body)
      event = sources(:github).receive(Webhook.new(headers: { "x-github-event" => "push" }, body: body.to_json))
      event.deliveries.sole.update!(status: :delivered, delivered_at: Time.current, fields_found: Transform.run_event(connection.transform, event, "slack").found)
    end

    def pushed(by:)
      { source_id: sources(:github).id, headers: { "x-github-event" => "push" }, body: { pusher: { name: by } }.to_json, topic: "push", what: "#{by} pushed", created_at: 1.minute.ago, updated_at: 1.minute.ago }
    end

    def connect_as(user, *parts)
      Current.set(session: user.sessions.create!) { Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending(*parts)) }
    end

    def save_as(user, connection, *parts)
      Current.set(session: user.sessions.create!) { connection.update!(transform: sending(*parts)) }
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

    def focused = page.active_element.then { [ it["role"], it["aria-label"] || it.text ] }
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
