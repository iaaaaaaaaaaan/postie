require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class EventsTest < ApplicationSystemTestCase
  include DesignAudit
  include LivePageTestHelper

  LONG_NAME = "billing" * 20
  LONG_PAYLOAD = { url: "https://example.com/#{"0f7c1b9a4d2e" * 40}" }.to_json
  BUSY = { response_code: 503, response_body: "busy" }
  ATTEMPTS = {
    "pending" => [ { duration: 10_020, error: "Slack did not answer in time." } ],
    "delivered" => [ BUSY, { response_code: 200, response_body: "ok" } ],
    "failed" => [ BUSY ] * 4 + [ { request_body: LONG_PAYLOAD, response_code: 404, response_body: LONG_NAME * 200 } ]
  }

  setup { @event = events(:push) }
  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the event screens #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      sources(:github).update!(name: LONG_NAME)
      event = sources(:github).events.create!(body: LONG_PAYLOAD, headers: { "x-signature" => "sha256=#{"ab" * 100}" })
      Delivery.statuses.each_key { |status| create_delivery event, ATTEMPTS.fetch(status, []), status:, last_error: ("Slack answered 404 #{LONG_NAME}" if status == "failed"), skip_reason: ("The #{LONG_NAME} case took this event and had no Send, so postie sent nothing." if status == "skipped") }
      sources(:shop).events.create!(body: { list: [ "a" * 300 ] * 1000 }.to_json, headers: {})

      visit event_path(event)
      assert_selector "h1", text: "Event #{event.id}"
      assert_attempts_open
      assert_design "event #{label}", lacking: [ "controls", "scroll regions" ]
      find("summary", text: "3 earlier tries").click
      assert_selector "summary", text: "Slack answered 503", count: 5
      assert_design "event #{label}, earlier tries open", lacking: [ "controls", "scroll regions" ]

      visit event_path(sources(:shop).events.last)
      assert_text "No connection sent this event."
      assert_text "Here are the first 128 KB of its 296 KB."
      assert_design "event #{label}, large and without deliveries", lacking: [ "controls", "scroll regions" ]

      visit source_path(event.source)
      assert_text "Latest events"
      assert_design "source with events #{label}"

      row = find(".log-row", text: LONG_PAYLOAD.first(20))
      scroll_to row, align: :center # its details load once they are in view, as a person who opens them sees them
      row.find(".log-toggle").click
      assert_text "x-signature"
      assert_attempts_open
      assert_design "source with events #{label}, row expanded"
    end
  end

  test "an expanded row loads the event, and its links leave the row" do
    sign_in_as users(:one)
    visit source_path(@event.source)
    assert_no_text "x-github-event"

    expand_row
    within ".log-details" do
      assert_text '"pusher": {'
      assert_text "x-github-event"
      click_on "github"
    end

    assert_no_selector ".log-details"
    assert_current_path source_path(@event.source)
  end

  { "on its page" => -> { visit event_path(@event) }, "in its row" => -> { visit source_path(@event.source); expand_row } }.each do |place, open|
    test "the keyboard opens the earlier tries of an event #{place}" do
      create_delivery @event, [ BUSY ] * 4, status: :delivered
      sign_in_as users(:one)
      instance_exec(&open)
      assert_selector "summary", text: "Slack answered 503", count: 1
      assert_no_text "busy"

      tab_to "3 earlier tries, the same answer"
      page.send_keys :enter
      assert_selector "summary", text: "Slack answered 503", count: 4

      tab_to "Slack answered 503"
      page.send_keys :enter
      assert_text "busy"
    end
  end

  test "the time of an event leads to it" do
    sign_in_as users(:one)
    visit source_path(@event.source)

    within(".log-row") { find("a").click }

    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  test "a row leads to the event without JavaScript" do
    sign_in_as users(:one)
    emulate(scheme: "light", width: 1440, touch: false, javascript: false)
    visit source_path(@event.source)

    click_on "Open event #{@event.id}"

    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  test "a row expanded after the session ended leads to sign-in, and then to the event" do
    sign_in_as users(:one)
    visit source_path(@event.source)
    Session.destroy_all

    expand_row

    assert_current_path new_session_path
    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in"
    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  test "the page of an event follows its deliveries, and leaves closed what a person closed" do
    delivery = create_delivery(@event, [ BUSY ], status: :pending, next_attempt_at: 5.minutes.from_now)
    sign_in_as users(:one)
    visit event_path(@event)
    assert_text "Next try: again in"
    find("summary", text: "Slack answered 503").click
    assert_no_text "busy"

    # The page reads itself again when it starts to listen. Only then does a change prove that it hears.
    read_again
    assert_no_text "busy"

    delivery.attempts.create!(sent_at: Time.current, duration: 80, request_body: "{}", response_code: 200, response_body: "ok")
    delivery.update!(status: :delivered)

    assert_selector "summary", text: "Slack answered 200", wait: CATCH_UP
    assert_no_text "Next try"
  end

  test "a person reads why an event did not go out, changes the rule, and the event still says why it did not" do
    then_said = "Skipped at Only continue if: the event did not match its rules, so postie sent nothing."
    rule = { value: { path: "body.action", fns: [] }, op: "is", right: "closed" }
    transform = sending("Hello").tap { it["steps"].unshift({ id: "f1", type: "filter", match: "all", rules: [ rule ] }) }
    Connection.create!(source: sources(:github), destination: destinations(:deploys), transform:)
    event, _ = perform_enqueued_jobs { %w[ opened closed ].map { |action| sources(:github).events.create!(body: { action: }.to_json, headers: {}) } }
    sign_in_as users(:one)

    visit event_path(event)
    assert_text then_said
    click_on "github to deploys"
    assert_selector ".output-status", text: "Skip · Webhook ##{event.id} Skipped at Only continue if: the event does not match its rules, so postie sends nothing.", normalize_ws: true
    fill_in "value", with: "opened"
    assert_selector ".output-status", text: "Send"
    click_on "Save", exact: true
    assert_text "Updated github to deploys."

    visit event_path(event)
    assert_text then_said
  end

  test "the page of an event shows a failure that someone else said nobody needs" do
    create_delivery(@event, [ BUSY ], status: :failed)
    sign_in_as users(:one)
    visit event_path(@event)
    assert_button "No longer needed"
    read_again

    Delivery.failed.dismiss(by: users(:two))

    assert_text "#{users(:two).name} said at", wait: CATCH_UP
    assert_no_button "No longer needed"
  end

  test "Copied stays when the page reads itself again" do
    sign_in_as users(:one)
    visit event_path(@event)
    # Here the word stays for a minute, so it is not gone by itself before the page has read itself again.
    page.execute_script "const { setTimeout } = window; window.setTimeout = (run, time) => setTimeout(run, time === 2000 ? 60_000 : time)"

    click_on "Copy", match: :first
    assert_text "Copied"
    read_again
    assert_text "Copied"
  end

  private
    def create_delivery(event, attempts, **)
      destination = Destination::Slack.create!(name: LONG_NAME, webhook_url: "http://127.0.0.1:9/a")
      connection = Connection.create!(source: event.source, destination:, transform: sending("Hello"))

      delivery = event.deliveries.create!(connection:, **)
      attempts.each { |attempt| delivery.attempts.create!(sent_at: Time.current, duration: 212, request_body: '{"text":"Hello"}', **attempt) }
      delivery
    end

    def assert_attempts_open
      assert_text "There was no answer."
      assert_text "Response 404"
      assert_text "[postie kept only the first 16 KB.]"
    end

    def tab_to(text)
      50.times do
        page.send_keys :tab
        return if page.active_element.text.include?(text)
      end
      flunk "Tab does not reach #{text.inspect}"
    end

    def expand_row
      find(".log-toggle[aria-expanded=false]").click
    end
end
