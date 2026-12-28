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
    find("summary", text: "History 1 earlier version").click
    assert_equal [ [ "one@example.com changed the message", "Saved" ], [ "two@example.com saved it", "Use this version" ] ], versions_shown

    find("[aria-label='Message text']").send_keys " a commit"
    assert_preview "Someone pushed a commit"
    before = places
    within(".history-version:last-child") { click_on "Use this version" }
    assert_preview "Pushed by octocat"
    assert_equal before, places, "a version that comes into the draft moves what a person presses next"
    assert_equal sending("Someone pushed"), connection.reload.transform

    click_on "Back to your draft"
    assert_preview "Someone pushed a commit"
    within(".history-version:last-child") { click_on "Use this version" }
    assert_preview "Pushed by octocat"
    click_on "Save"
    assert_text "Updated github to deploys."

    assert_equal sending("Pushed by ", { path: "body.pusher.name" }), connection.reload.transform
    assert_equal [ users(:one), users(:one), users(:two) ], connection.versions.map(&:user)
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

    find("[aria-label='Message text']").send_keys :backspace, "somebody"
    assert_preview "By somebody"
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_no_selector ".shell-alarm"
    assert_empty connection.lost_fields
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
      find("[aria-label='Message text']").send_keys "Hello"
      find("summary", text: "History").click
      within(".history-version:last-child") { click_on "Use this version" }
      assert_button "Back to your draft"
      assert_design "history and lost field #{label}"

      connect_as users(:one), "About ", { path: "body.repository.full_name" }
      lose connection.source.connections.last, "body.#{LONG_NAME}"
      visit wire_path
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

    # Where the panes begin, and how high each version is.
    def places
      [ find(".editor-panes").rect.y, all(".history-version").map { |version| version.rect.height } ]
    end

    def versions_shown
      all(".history-version").map { [ it.find("p", match: :first).text.sub(/, .*/m, ""), it.all(".badge, button").map(&:text).join(", ") ] }
    end

    def assert_preview(text)
      assert_selector ".output-message-body", wait: 10 do |body|
        text === body.text.strip
      end
    end
end
