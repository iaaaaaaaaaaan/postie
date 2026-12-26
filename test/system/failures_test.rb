require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"
require "test_helpers/slack_test_helper"

class FailuresTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper
  include SlackTestHelper
  include DeliveryTestHelper # last, for its connect
  include DesignAudit
  include LivePageTestHelper

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"

  setup do
    Event.delete_all
    @github = sources(:github)
  end
  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "what needs a person, the choice of events and the page after it #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      ops, deploys, long, eng = connect(@github, "#ops"), connect(@github, "#deploys"), connect(sources(:shop), LONG_NAME), connect(@github, "#eng")
      events = 2.times.map { receive_event(@github, { deploys => :failed, eng => :delivered }, name: "payment_intent.succeeded") }
      receive_event(sources(:shop), { long => :failed })
      receive_event(@github, { ops => :retrying })
      ops.destination.update!(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable")
      Cause.behind(:outage, ops.destination)
      receive_event(@github, { eng => :failed })
      Cause.find_each { it.checks.create!(user: users(:one), error: "Slack did not answer in time.", ended_at: Time.current) }

      3.times { |number| connect(@github, "paused #{number}").pause }

      visit root_path
      assert_selector ".panel:has(#needs) .list-item", count: 5
      find("summary", text: "2 more need you").execute_script "this.parentElement.open = true"
      assert_design "what needs a person #{label}", lacking: [ "scroll regions" ]

      open_more "#deploys"
      read_again # so that the page holds the row that a person is in
      assert_design "the dots of a row #{label}", within: "details[open].menu", lacking: [ "scroll regions" ]
      click_on "Mark as not needed"
      assert_selector "dialog[open]", text: "Mark these 2 as not needed?"
      assert_design "the question #{label}", within: "dialog[open]", lacking: [ "scroll regions" ]

      Delivery.where(connection: eng).update_all(status: "delivered", delivered_at: Time.current)
      Delivery.where(connection: deploys).update_all(status: "pending")
      Cause.settle
      visit root_path
      assert_selector ".list-item", text: "#eng delivers again"
      assert_selector ".list-item", text: "Sending 2 to #deploys again"
      assert_design "what goes and what arrived #{label}", lacking: [ "scroll regions" ]

      visit root_path(choose: 1)
      check "All on this page"
      assert_design "the choice #{label}", lacking: [ "scroll regions" ]

      Delivery.where(connection: deploys).update_all(status: "failed")
      visit new_resend_path(event_ids: events)
      assert_selector ".list-item", count: 2
      assert_design "the page before sending #{label}", lacking: [ "scroll regions" ]
    end
  end

  test "a person goes to the first row, repairs, presses once, and the row answers at its place until all of it arrived" do
    slack = start_slack
    connection = connect(@github, "#deploys")
    first_message_sent connection
    3.times { receive_event(@github, { connection => :failed }) }
    connect(@github, "#eng").pause
    sign_in_as users(:one)

    click_on "3 failed"
    assert_selector "#needs:focus", visible: :all
    find(".button-primary", text: "Edit #deploys").click
    fill_in "Name", with: "#builds"
    click_on "Save"
    assert_text "Updated #builds."
    connection.destination.reload.tap { it.webhook_url = "#{slack.url}/services/a" }.save!(validate: false)
    assert_selector ".button-primary", text: "Send all 3 again", wait: CATCH_UP
    place = ->(row) { row.evaluate_script("(({ top, height }) => [ top, height ])(this.getBoundingClientRect())").map(&:round) }
    first = place.(row = find("#cause_#{Cause.sole.id}"))

    # Safari takes a finger beside a button that is off for one on the next button.
    button = find_button("Send all 3 again")
    button.execute_script <<~JS, find_link("Edit #builds")
      const { x, y } = this.getBoundingClientRect(), [ next ] = arguments
      const again = new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1, clientX: x + 4, clientY: y + 20 })
      addEventListener("turbo:submit-start", () => setTimeout(() => next.dispatchEvent(again), 100), { once: true })
    JS
    page.driver.browser.action.move_to(button.native, 4 - (button.rect.width / 2).to_i, 0).double_click.perform
    assert_selector ".list-item", text: "postie is sending one message to #builds."
    assert_button "Sending one…", disabled: true

    perform_enqueued_jobs only: LineJob # the next turn of the line of #builds sends the check
    assert_selector ".list-item", text: "Sending 2 to #builds again", wait: CATCH_UP
    assert_equal 1, slack.messages.size

    nil until perform_enqueued_jobs.zero? # a job for each turn of the line
    assert_selector ".list-item", text: "#builds delivers again", wait: CATCH_UP
    assert_no_selector ".shell-alarm"
    assert_equal first, place.(row), "so a later press at the same place presses nothing of the row below"
    assert_text "Updated #builds."

    # As in Safari, which gives no focus to a button that is pressed, and with a finger, which points at nothing.
    page.driver.browser.action.move_to_location(0, 0).perform
    last = place.(row = find(".list-item", text: "Paused"))
    find_button("Resume").execute_script "this.click()"
    assert_selector ".list-item", text: "Resumed now."
    assert_equal last, place.(row)
    assert_current_path root_path
  end

  test "a question that a person opens while the wire reads itself again stays open" do
    sign_in_as users(:one)
    first_message_sent deploys = connect(@github, "#deploys")
    receive_event(@github, { deploys => :failed })
    assert_selector ".list-item", text: "#deploys", wait: 10
    open_more "#deploys"
    page.execute_script <<~JS, find_button("Mark as not needed")
      addEventListener("turbo:before-fetch-request", () => arguments[0].click(), { once: true })
      addEventListener("turbo:load", () => document.title = "Read again", { once: true })
    JS

    receive_event(@github, body: '{"note":"meanwhile"}')
    assert_title "Read again", wait: 10
    assert_selector "dialog[open]", text: "Mark this one as not needed?"
    assert_no_selector ".line", text: "meanwhile"

    within("dialog[open]") { click_on "Cancel" }
    assert_selector ".line", text: "meanwhile", wait: 10

    open_more "#deploys"
    click_on "Mark as not needed"
    within("dialog[open]") { click_on "Mark as not needed" }
    assert_selector ".line", text: "Not needed"
    assert_no_selector "#needs", visible: :all
  end

  test "a person ticks events, finds older ones with them still ticked, hears how many are too many, and sends exactly those" do
    deploys = connect(@github, "#deploys")
    events = 52.times.map { receive_event(@github, { deploys => :failed }, at: 1.hour.ago) }
    sign_in_as users(:one)

    stub_const(Event::Choice, :TICKED, 2) do
      click_on "Send events again…"
      assert_selector "h1", text: "Send events again"

      receive_event(@github, body: '{"note":"meanwhile"}')
      tick events.last
      assert_text "1 of 50 chosen"
      click_on "Show older events"
      assert_selector ".line", count: 53
      assert_text "1 of 53 chosen"
      tick events.first
      assert_text "2 of 53 chosen"

      check "All on this page"
      assert_text "53 chosen, and at most 2 can be ticked. Filter the wire, then take all of them."
      assert_button "Go on", disabled: true

      # As after 200 lines, when the older ones have a page of their own.
      visit root_path(choose: 1, before: events[10].id, event_ids: [ events.last.id ])
      tick events.first
      assert_text "1 of 10 chosen, and 1 on newer pages"
    end

    click_on "Go on"
    assert_selector "h1", text: "Send 2 events again"
    click_on "Send again"
    assert_text "Sending 2 deliveries again, oldest first."
    assert_equal [ events.first.id, events.last.id ], Delivery.pending.order(:event_id).pluck(:event_id)
  end

  test "without JavaScript, a person finds an event and sends it again" do
    event = receive_event(@github, { connect(@github, "#deploys") => :failed }, body: '{"note":"needle"}')
    receive_event(@github)
    sign_in_as users(:one)
    visit users_path
    cdp "Emulation.setScriptExecutionDisabled", value: true

    # Chrome fails a look at an element of a page that it is leaving, so the address comes first.
    click_on "The wire"
    assert_current_path root_path
    fill_in "Find in events", with: "needle"
    click_on "Find"
    assert_current_path(/find=needle/)
    assert_selector ".line", count: 1
    click_on "Send events again…"
    assert_current_path(/choose=1/)
    assert_no_text "All on this page"
    tick event
    click_on "Go on"
    assert_current_path new_resend_path, ignore_query: true
    click_on "Send again"
    assert_current_path root_path
    assert_text "Sent again by one@example.com, now"
    assert Delivery.sole.pending?
  ensure
    cdp "Emulation.setScriptExecutionDisabled", value: false
  end

  private
    # Without it, the guide of a first run speaks for the newest failure, and no row does.
    def first_message_sent(connection)
      receive_event(@github, { connection => :delivered }, at: 1.day.ago)
    end

    def open_more(name)
      find("summary", text: "More for #{name}").click
    end

    def tick(event)
      find("input[name='event_ids[]'][value='#{event.id}']").check
    end
end
