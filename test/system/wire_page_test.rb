require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class WirePageTest < ApplicationSystemTestCase
  include DeliveryTestHelper
  include DesignAudit

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"
  PLACES = [ "/", "/connections", "/destinations", "/sources", "/users", "/account" ]

  setup { @github = sources(:github) }
  teardown do
    stop_emulating
    cdp "Network.disable"
  end

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the wire #{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      sources(:shop).update!(name: LONG_NAME)
      eng, deploys, ops = connect(@github, "eng"), connect(@github, "deploys"), connect(sources(:shop), LONG_NAME)
      name = "pull_request · opened"
      receive_event(@github, at: 2.days.ago)
      receive_event(@github, { eng => :delivered, deploys => :retrying }, name:, refused_at: 1.hour.ago, body: { action: "opened", pull_request: { title: "Retry with backoff" } }.to_json)
      receive_event(@github, { eng => :queued, deploys => :skipped }, name:)
      receive_event(sources(:shop), { ops => :failed }, body: { LONG_NAME => LONG_NAME, name: "x" * 40 }.to_json)
      50.times { receive_event(@github, at: 1.day.ago) }
      Source.find_each { |source| source.receive(Webhook.new(body: "hello")) }
      @github.refused_requests.update_all(passes: true)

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
    page.execute_script "document.querySelector('.wire-filters').dataset.controller = ''"
    fill_in "Find in events", with: "need"
    receive_event(@github, body: '{"note":"haystack"}')
    assert_selector ".line", text: "haystack"
    assert_field "Find in events", with: "need"

    page.execute_script "document.querySelector('.wire-filters').dataset.controller = 'filter'"
    find_field("Find in events").send_keys "le"
    assert_no_selector ".line", text: "haystack"
    assert_selector ".line", text: "needle"
    assert_equal "needle", Rack::Utils.parse_query(URI(current_url).query)["find"]
  end

  test "a page that is slow to load still follows a busy wire" do
    sign_in_as users(:one)
    visit root_path
    slow_down 1500

    20.times { receive_event(@github); sleep 0.3 }

    assert_selector ".line", minimum: 3, wait: 0
  end

  test "the page does not read itself again while a person leaves it" do
    sign_in_as users(:one)
    visit root_path
    receive_event(@github)
    assert_selector ".line", count: 2
    slow_down 2500

    receive_event(@github)
    click_on "Users"

    assert_selector "h1", text: "Users", wait: 10
  end

  test "the page does not read itself again while what a person chose is on its way" do
    sign_in_as users(:one)
    visit root_path
    receive_event(@github)
    assert_selector ".line", count: 2
    slow_down 2500

    find("[aria-label='How far back']").select "Last hour"
    receive_event(@github)

    assert_filters range: "hour"
  end

  test "the page goes on after a form that did not arrive" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script "document.addEventListener('turbo:submit-end', () => document.title = 'Over')"
    cdp "Network.enable"
    cdp "Network.setBlockedURLs", urls: [ "*range=hour*" ]
    find("[aria-label='How far back']").select "Last hour"
    assert_title "Over"

    receive_event(@github, body: '{"note":"after"}')

    assert_selector ".line", text: "after"
  end

  test "a page is busy while a person leaves it, and not while it reads itself again" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script "document.addEventListener('turbo:visit', () => setTimeout(() => document.title = `Busy: ${document.documentElement.ariaBusy}`))"
    slow_down 1500

    receive_event(@github)
    assert_title "Busy: null"
    click_on "Users"
    assert_title "Busy: true"
  end

  test "the name of a source stays while the page reads itself again" do
    Source.delete_all
    sign_in_as users(:one)
    visit root_path
    fill_in "What will send you webhooks?", with: "github"
    find("h1").click

    page.execute_script <<~JS
      const stream = document.querySelector("turbo-cable-stream-source")
      document.addEventListener("turbo:load", () => document.title = "Caught up")
      stream.toggleAttribute("connected")
      stream.toggleAttribute("connected")
    JS

    assert_title "Caught up"
    assert_field "What will send you webhooks?", with: "github"
  end

  test "a person narrows the wire, opens an event and comes back to the same wire" do
    failed = receive_event(@github, { connect(@github) => :failed }, body: '{"note":"broken"}')
    receive_event(sources(:shop), body: '{"note":"fine"}')
    sign_in_as users(:one)

    check "Needs attention"
    assert_no_selector ".line", text: "fine"
    find("[aria-label='How far back']").select "Last hour"
    assert_filters attention: 1, range: "hour"

    find(".line", text: "broken").find("a").click
    assert_selector "h1", text: "Event #{failed.id}"
    click_on "Back to the wire"

    assert_filters attention: 1, range: "hour"
    assert_selector ".line", count: 1
  end

  { "before the first one leaves" => false, "while the first one is on its way" => true }.each do |moment, on_its_way|
    test "a person who uses one filter after another #{moment} gets both" do
      receive_event(@github, body: '{"note":"beat 1"}')
      receive_event(@github, body: '{"note":"other"}')
      receive_event(sources(:shop), body: '{"note":"beat 2"}')
      sign_in_as users(:one)
      visit root_path
      slow_down 1500

      fill_in "Find in events", with: "beat"
      assert_selector ".wire-filters[aria-busy]" if on_its_way
      choose "github"
      assert_selector ".line", count: 1, text: "beat 1", wait: 10
      assert_filters source_id: @github.id, find: "beat"

      choose "shop"
      assert_selector ".wire-filters[aria-busy]" if on_its_way
      fill_in "Find in events", with: "other"
      assert_selector ".empty-state", text: "“other”", wait: 10
      assert_filters source_id: sources(:shop).id, find: "other"
    end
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
    visit users_path
    emulate(scheme: "light", width: 1440, touch: false, javascript: false)
    click_on "The wire"
    assert_current_path root_path # Before any element, because each step loads another document.

    fill_in "Find in events", with: "needle"
    click_on "Find"
    assert_current_path(/find=needle/)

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

  test "the bar of a phone covers nothing at the end of the page" do
    Event.insert_all!(Array.new(60) { { source_id: @github.id, headers: {}, body: "1" } })
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)
    assert_selector ".line", count: 50
    page.execute_script "scrollTo(0, document.documentElement.scrollHeight)"

    bottom, bar = page.evaluate_script(<<~JS)
      [ document.querySelector(".shell-main").lastElementChild.getBoundingClientRect().bottom, document.querySelector(".shell-nav").getBoundingClientRect().top ]
    JS
    assert_operator bottom, :<=, bar
  end

  test "the count of failed deliveries fits in the narrow navigation, and has its words" do
    connection = connect(@github)
    Event.insert_all!(Array.new(1280) { { source_id: @github.id, headers: {}, body: "1" } })
    Delivery.insert_all!(@github.events.ids.last(1280).map { { event_id: it, connection_id: connection.id, status: "failed", next_attempt_at: Time.current } })
    emulate(scheme: "light", width: 1024, touch: false)
    sign_in_as users(:one)

    links = cdp("Accessibility.getFullAXTree")["nodes"].select { |node| node.dig("role", "value") == "link" }.map { |node| node.dig("name", "value") }
    assert_includes links, "1,280 failed"
    assert_operator page.evaluate_script("document.querySelector('.shell-alarm strong').offsetHeight"), :<, 30
    assert_equal 56, page.evaluate_script("document.querySelector('.shell-alarm').offsetWidth")
  end

  test "every place is in reach from the navigation of a phone" do
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)

    { "Connect" => "Connections", "Targets" => "Destinations", "Sources" => "Sources", "Users" => "Users", "Account" => "Your account", "Wire" => "The wire" }.each do |place, title|
      within(".shell-nav") { click_on place }
      assert_selector "h1", text: title
    end
  end

  private
    def assert_filters(**filters)
      assert_current_path "/?#{URI.encode_www_form({ source_id: "", attention: nil, find: "", range: "", **filters }.compact)}", wait: 10
    end

    def slow_down(milliseconds)
      cdp "Network.enable"
      cdp "Network.emulateNetworkConditions", offline: false, latency: milliseconds, downloadThroughput: -1, uploadThroughput: -1
    end
end
