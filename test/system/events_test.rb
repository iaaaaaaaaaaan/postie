require "application_system_test_case"
require "test_helpers/design_audit"

class EventsTest < ApplicationSystemTestCase
  include DesignAudit

  LONG_NAME = "billing" * 20
  LONG_PAYLOAD = { url: "https://example.com/#{"0f7c1b9a4d2e" * 40}" }.to_json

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
      Delivery.statuses.each_key { |status| create_delivery event, status:, last_error: ("Slack answered 404 #{LONG_NAME}" if status == "failed") }
      50.times { sources(:shop).events.create!(body: "{}", headers: {}) }

      visit events_path(page: 2)
      assert_text "51 to 52 of 52 events"
      assert_design "events #{label}", lacking: [ "controls" ]

      find("summary", text: "All sources").click
      assert_selector "details[open]"
      assert_design "events #{label}, menu open", within: "details[open]", lacking: [ "controls" ]
      click_on LONG_NAME
      assert_selector "summary", text: LONG_NAME
      assert_design "events #{label}, of a source with a long name", lacking: [ "controls" ]

      within(".log-row", text: LONG_PAYLOAD.first(20)) { find(".log-toggle").click }
      assert_text "x-signature"
      assert_design "events #{label}, row expanded", lacking: [ "controls" ]

      within(".log-row", text: LONG_PAYLOAD.first(20)) { click_on event.created_at.to_fs(:db) }
      assert_selector "h1", text: "Event #{event.id}"
      assert_design "event #{label}", lacking: [ "controls", "scroll regions" ]

      visit event_path(sources(:shop).events.last)
      assert_text "No connection sent this event."
      assert_design "event #{label}, without deliveries", lacking: [ "controls", "scroll regions" ]

      visit source_path(event.source)
      assert_text "Latest events"
      assert_design "source with events #{label}", lacking: [ "controls" ]

      Event.delete_all
      visit events_path
      assert_text "No events yet"
      assert_design "events #{label}, empty", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "an expanded row loads the event, and its links leave the row" do
    sign_in_as users(:one)
    assert_no_text "x-github-event"

    expand_row
    within ".log-details" do
      assert_text '"pusher": {'
      assert_text "x-github-event"
      click_on "github"
    end

    assert_current_path source_path(@event.source)
    assert_selector "h1", text: "github"
  end

  test "the time of an event leads to it" do
    sign_in_as users(:one)

    within(".log-row") { find("a").click }

    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  test "a row leads to the event without JavaScript" do
    sign_in_as users(:one)
    emulate(scheme: "light", width: 1440, touch: false, javascript: false)
    visit events_path

    click_on "Open event #{@event.id}"

    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  test "a row expanded after the session ended leads to sign-in, and then to the event" do
    sign_in_as users(:one)
    Session.destroy_all

    expand_row

    assert_current_path new_session_path
    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in"
    assert_current_path event_path(@event)
    assert_text '"pusher": {'
  end

  private
    def create_delivery(event, **)
      destination = Destination::Slack.create!(name: LONG_NAME, webhook_url: "http://127.0.0.1:9/a")
      connection = Connection.create!(source: event.source, destination:, transform: sending("Hello"))

      event.deliveries.create!(connection:, **)
    end

    def expand_row
      find(".log-toggle[aria-expanded=false]").click
    end
end
