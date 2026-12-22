require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/slack_test_helper"

class FailuresTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper
  include SlackTestHelper
  include DeliveryTestHelper # last, for its connect
  include DesignAudit

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"

  setup do
    Event.delete_all
    @github = sources(:github)
  end
  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the cards, the choice of events and the page after it #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)
      ops, deploys, long, eng = connect(@github, "#ops"), connect(@github, "#deploys"), connect(sources(:shop), LONG_NAME), connect(@github, "#eng")
      events = 2.times.map { receive_event(@github, { deploys => :failed, eng => :delivered }, name: "payment_intent.succeeded") }
      receive_event(sources(:shop), { long => :failed })
      receive_event(@github, { ops => :retrying })
      ops.destination.update!(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable")
      Cause.behind(:outage, ops.destination)
      receive_event(@github, { eng => :failed })
      Cause.find_each { it.checks.create!(user: users(:one), error: "Slack did not answer in time.", ended_at: Time.current) }

      visit root_path
      assert_selector ".card", count: 3
      assert_selector ".cards summary", text: "1 more"
      assert_design "cards #{label}", lacking: [ "scroll regions" ]

      within(".card", text: "#deploys") { click_on "No longer needed" }
      assert_selector "dialog[open]", text: "Nobody needs these 2?"
      assert_design "the question #{label}", within: "dialog[open]", lacking: [ "scroll regions" ]

      Delivery.where(connection: eng).update_all(status: "delivered")
      Delivery.where(connection: deploys).update_all(status: "pending")
      Cause.settle
      visit root_path
      assert_selector ".card.tone-success", text: "#eng delivers again"
      assert_selector ".card.tone-info", text: "Sending 2 to #deploys again"
      assert_design "what goes and what arrived #{label}", lacking: [ "scroll regions" ]

      visit root_path(choose: 1)
      check "All on this page"
      assert_design "the choice #{label}", lacking: [ "scroll regions" ]

      Delivery.where(connection: deploys).update_all(status: "failed")
      visit new_resend_path(event_ids: events)
      assert_selector ".resend", count: 2
      assert_design "the page before sending #{label}", lacking: [ "scroll regions" ]
    end
  end

  test "a person sees why, presses once, and the card follows until all of it arrived" do
    slack = start_slack
    connection = connect(@github, "#deploys")
    connection.destination.tap { it.webhook_url = "#{slack.url}/services/a" }.save!(validate: false)
    first_message_sent connection
    3.times { receive_event(@github, { connection => :failed }) }
    sign_in_as users(:one)

    within(".card", text: "#deploys does not take what postie sends") { click_on "Send all 3 again" }
    assert_selector ".card", text: "postie is sending one message to #deploys."
    assert_button "Sending one…", disabled: true

    perform_enqueued_jobs only: LineJob # the next turn of the line of #deploys sends the check
    assert_selector ".card", text: "Sending 2 to #deploys again"
    assert_equal 1, slack.messages.size

    nil until perform_enqueued_jobs.zero? # a job for each turn of the line
    assert_selector ".card", text: "#deploys delivers again"
    assert_no_selector ".shell-alarm"
  end

  test "a question stays open while the wire gets more events" do
    sign_in_as users(:one)
    first_message_sent deploys = connect(@github, "#deploys")
    receive_event(@github, { deploys => :failed })

    click_on "No longer needed"
    assert_selector "dialog[open]"
    receive_event(@github, body: '{"note":"meanwhile"}')
    assert_not page.has_selector?(".line", text: "meanwhile", wait: 5), "the wire read itself again under the question"
    assert_selector "dialog[open]", text: "Nobody needs this one?"

    within("dialog[open]") { click_on "Cancel" }
    assert_selector ".line", text: "meanwhile", wait: 10

    click_on "No longer needed"
    within("dialog[open]") { click_on "No longer needed" }
    assert_selector ".alert", text: "1 delivery of #deploys no longer counts as failed."
    assert_no_selector ".card"
  end

  test "a question opened while the wire reads itself again stays open" do
    sign_in_as users(:one)
    first_message_sent deploys = connect(@github, "#deploys")
    receive_event(@github, { deploys => :failed })
    assert_selector ".card", text: "#deploys"
    page.execute_script <<~JS
      addEventListener("turbo:before-fetch-request", () => document.documentElement.dataset.asking = "")
      addEventListener("turbo:render", () => delete document.documentElement.dataset.asking)
    JS
    cdp "Network.enable"
    cdp "Network.emulateNetworkConditions", offline: false, latency: 1500, downloadThroughput: -1, uploadThroughput: -1

    receive_event(@github, body: '{"note":"meanwhile"}')
    assert_selector "html[data-asking]", visible: :all, wait: 30 # the page waits 5 times as long as it took last, up to 30 s
    click_on "No longer needed"
    assert_selector "dialog[open]"
    assert_no_selector "html[data-asking]", visible: :all, wait: 30
    assert_selector "dialog[open]", text: "Nobody needs this one?", wait: 0
    assert_no_selector ".line", text: "meanwhile"

    cdp "Network.disable"
    within("dialog[open]") { click_on "Cancel" }
    assert_selector ".line", text: "meanwhile", wait: 30
  ensure
    cdp "Network.disable"
  end

  test "a person ticks events, finds older ones with them still ticked, and sends exactly those" do
    deploys = connect(@github, "#deploys")
    events = 52.times.map { receive_event(@github, { deploys => :failed }, at: 1.hour.ago) }
    sign_in_as users(:one)
    click_on "Send events again…"
    assert_selector "h1", text: "Send events again"

    receive_event(@github, body: '{"note":"meanwhile"}')
    tick events.last
    assert_text "1 of 50 chosen"
    click_on "Show older events"
    assert_selector ".line", count: 53
    tick events.first
    assert_text "2 of 53 chosen"

    click_on "Go on"
    assert_selector "h1", text: "Send 2 events again"
    click_on "Send again"
    assert_text "Sending 2 deliveries again, oldest first."
    assert_equal [ events.first.id, events.last.id ], Delivery.pending.order(:event_id).pluck(:event_id)
  end

  test "a person who ticks more events than an address holds hears it before, and not from the server" do
    deploys = connect(@github, "#deploys")
    ids = Event.insert_all!(Array.new(260) { { source_id: @github.id, headers: {}, body: "1" } }, returning: :id).rows.flatten
    Delivery.insert_all!(ids.map { { event_id: it, connection_id: deploys.id, status: "delivered", next_attempt_at: Time.current } })
    sign_in_as users(:one)

    visit root_path(choose: 1, limit: 200)
    check "All on this page"
    assert_text "200 of 200 chosen"
    click_on "Show older events"
    assert_selector ".line", count: 50, wait: 10
    click_on "Show older events"
    assert_selector ".line", count: 60, wait: 10
    check "All on this page"
    assert_text "260 chosen, and at most 250 can be ticked. Filter the wire, then take all of them."
    assert_button "Go on", disabled: true

    ids.first(10).each { uncheck_event it }
    assert_text "50 of 60 chosen, and 200 on newer pages"
    click_on "Go on"
    assert_selector "h1", text: "Send 250 events again"
  end

  test "a person ticks events and sends them without JavaScript" do
    event = receive_event(@github, { connect(@github, "#deploys") => :failed })
    sign_in_as users(:one)
    cdp "Emulation.setScriptExecutionDisabled", value: true

    visit root_path(choose: 1)
    assert_no_text "All on this page"
    tick event
    # Chrome fails a look at an element of a page that it is leaving, so the address comes first.
    click_on "Go on"
    assert_current_path new_resend_path, ignore_query: true
    click_on "Send again"
    assert_current_path root_path
    assert_text "Sending 1 delivery again."
    assert Delivery.sole.pending?
  ensure
    cdp "Emulation.setScriptExecutionDisabled", value: false
  end

  private
    # Without it, the guide of a first run speaks for the newest failure, and no card does.
    def first_message_sent(connection)
      receive_event(@github, { connection => :delivered }, at: 1.day.ago)
    end

    def uncheck_event(id)
      find("input[name='event_ids[]'][value='#{id}']").uncheck
    end

    def tick(event)
      find("input[name='event_ids[]'][value='#{event.id}']").check
    end
end
