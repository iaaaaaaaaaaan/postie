require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class WirePageTest < ApplicationSystemTestCase
  include DeliveryTestHelper
  include DesignAudit

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"
  PLACES = [ "/", "/connections", "/destinations", "/sources", "/users", "/account" ]

  setup { @github = sources(:github) }
  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the wire #{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      sources(:shop).update!(name: LONG_NAME)
      eng, deploys, ops = connect(@github, "eng"), connect(@github, "deploys"), connect(sources(:shop), LONG_NAME)
      headers = { "x-github-event" => "pull_request" }
      receive_event(@github, at: 2.days.ago)
      receive_event(@github, { eng => :delivered, deploys => :retrying }, headers:, body: { action: "opened", pull_request: { title: "Retry with backoff" } }.to_json)
      receive_event(@github, { eng => :queued, deploys => :skipped }, headers:)
      receive_event(sources(:shop), { ops => :failed }, body: { LONG_NAME => LONG_NAME, name: "x" * 40 }.to_json)
      50.times { receive_event(@github, at: 1.day.ago) }

      visit root_path
      assert_link "Show older events"
      assert_design "wire #{label}", lacking: [ "scroll regions" ]

      visit root_path(before: Event.maximum(:id), attention: 1, source_id: @github.id, find: "backoff")
      assert_link "Back to the newest"
      assert_design "wire #{label}, filtered", lacking: [ "scroll regions" ]

      visit root_path(find: LONG_NAME * 2)
      assert_link "Clear the search"
      assert_design "wire #{label}, nothing found", lacking: [ "scroll regions" ]

      Event.delete_all
      visit root_path
      assert_selector "h1", text: "Send a webhook here"
      assert_design "wire #{label}, without events", lacking: [ "controls", "scroll regions" ]

      [ Connection, Source ].each(&:destroy_all)
      visit root_path
      assert_selector "h1", text: "Name a source to get its URL"
      assert_design "wire #{label}, without sources", lacking: [ "scroll regions" ]
    end
  end

  test "an event, and then what became of it, appear without a reload" do
    sign_in_as users(:one)
    assert_no_selector ".strip"
    page.execute_script "window.firstDocument = true"

    event = receive_event(@github, { connect(@github, "eng") => :queued }, body: '{"type":"invoice.paid"}')
    assert_selector ".line", text: /github\s+invoice\.paid/
    assert_selector ".line-end", text: /eng\s+Queued/

    event.deliveries.sole.update!(status: :delivered)
    assert_selector ".line-end", text: /eng\s+Delivered/
    assert page.evaluate_script("window.firstDocument")
  end

  test "a page that lost its stream catches up when it has it again" do
    sign_in_as users(:one)
    visit root_path
    assert_selector ".line", count: 1

    Event.insert!({ source_id: @github.id, headers: {}, body: '"missed"' })
    page.execute_script "document.querySelector('turbo-cable-stream-source').toggleAttribute('connected')"
    assert_no_selector ".line", text: "missed"
    page.execute_script "document.querySelector('turbo-cable-stream-source').toggleAttribute('connected')"

    assert_selector ".line", text: "missed"
  end

  test "what a person types stays while events arrive, and then finds one" do
    sign_in_as users(:one)
    receive_event(@github, body: '{"note":"needle"}')
    assert_selector ".line", text: "needle"

    # Without its controller, the field does not search by itself.
    page.execute_script "document.querySelector('.wire-find').dataset.controller = ''"
    fill_in "Find in events", with: "need"
    receive_event(@github, body: '{"note":"haystack"}')
    assert_selector ".line", text: "haystack"
    assert_field "Find in events", with: "need"

    page.execute_script "document.querySelector('.wire-find').dataset.controller = 'filter'"
    find_field("Find in events").send_keys "le"
    assert_no_selector ".line", text: "haystack"
    assert_selector ".line", text: "needle"
    assert_equal "needle", Rack::Utils.parse_query(URI(current_url).query)["find"]
  end

  test "a person narrows the wire, opens an event and comes back to the same wire" do
    failed = receive_event(@github, { connect(@github) => :failed }, body: '{"note":"broken"}')
    receive_event(sources(:shop), body: '{"note":"fine"}')
    sign_in_as users(:one)

    click_on "Needs attention"
    assert_no_selector ".line", text: "fine"
    find("[aria-label='How far back']").select "Last hour"
    assert_current_path root_path(attention: 1, find: "", range: "hour")

    find(".line", text: "broken").find("a").click
    assert_selector "h1", text: "Event #{failed.id}"
    click_on "Back to the wire"

    assert_current_path root_path(attention: 1, find: "", range: "hour")
    assert_selector ".line", count: 1
  end

  test "older events come under the ones on the page, which does not jump" do
    Event.insert_all!(Array.new(60) { { source_id: @github.id, headers: {}, body: "1" } })
    sign_in_as users(:one)
    assert_selector ".line", count: 50
    scroll_to find_link("Show older events")
    top = page.evaluate_script("scrollY")

    click_on "Show older events"

    assert_selector ".line", count: 61
    assert_operator top, :>, 0
    assert_equal top, page.evaluate_script("scrollY")
    assert_no_link "Show older events"
  end

  test "the wire works without JavaScript" do
    receive_event(@github, body: '{"note":"needle"}')
    sign_in_as users(:one)
    emulate(scheme: "light", width: 1440, touch: false, javascript: false)
    click_on "The wire"
    assert_button "Find"

    fill_in "Find in events", with: "needle"
    click_on "Find"

    assert_selector ".line", count: 1
    assert_selector ".line", text: "needle"
  end

  { 320 => [ 320, 56 ], 1279 => [ 80, nil ], 1280 => [ 240, nil ] }.each do |width, (nav_width, nav_height)|
    test "the navigation has one shape on every page at #{width}px" do
      connection = connect(@github)
      event = receive_event(@github, { connection => :failed })
      emulate(scheme: "light", width:, touch: false)
      sign_in_as users(:one)

      shapes = [ *PLACES, event_path(event), edit_connection_path(connection) ].map do |path|
        visit path
        assert_selector ".shell-place[aria-current=page]", count: 1
        page.evaluate_script(<<~JS)
          [...document.querySelectorAll(".shell-nav, .shell-place")].map((element) => {
            const { x, y, width, height } = element.getBoundingClientRect()
            return [ x, y, width, height ].map(Math.round)
          })
        JS
      end

      assert_equal 1, shapes.uniq.size, shapes.uniq.inspect
      assert_in_delta nav_width, shapes.first.first[2], 1
      assert_in_delta nav_height, shapes.first.first[3], 1 if nav_height
    end
  end

  test "every place is in reach from the navigation of a phone" do
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)

    { "Connect" => "Connections", "Targets" => "Destinations", "Sources" => "Sources", "Users" => "Users", "Account" => "Your account", "Wire" => "The wire" }.each do |place, title|
      within(".shell-nav") { click_on place }
      assert_selector "h1", text: title
    end
  end
end
