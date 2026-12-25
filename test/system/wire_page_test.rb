require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class WirePageTest < ApplicationSystemTestCase
  include DeliveryTestHelper
  include DesignAudit
  include LivePageTestHelper

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"
  PLACES = [ "/", "/connections", "/destinations", "/sources", "/users", "/account" ]

  setup { @github = sources(:github) }
  teardown do
    stop_emulating
    cdp "Network.disable"
  end

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the wire #{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      sources(:shop).update!(name: LONG_NAME)
      eng, deploys, ops = connect(@github, "eng"), connect(@github, "deploys"), connect(sources(:shop), LONG_NAME)
      name = "pull_request · opened"
      receive_event(@github, at: 2.days.ago)
      receive_event(@github, { eng => :delivered, deploys => :retrying }, name:, refused_at: 1.hour.ago, body: { action: "opened", pull_request: { title: "Retry with backoff" } }.to_json)
      receive_event(@github, { eng => :queued, deploys => :skipped }, name:)
      receive_event(sources(:shop), { ops => :failed }, body: { LONG_NAME => LONG_NAME, name: "x" * 40 }.to_json)
      Delivery.delivered.update_all(bundle_at: Time.current)
      eng.pause
      deploys.destination.update!(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable")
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
      assert_design "wire #{label}, without events", lacking: [ "scroll regions" ]
    end
  end

  test "an event, and then what became of it, appear without a reload" do
    sign_in_as users(:one)
    assert_no_selector ".healthy, .list-item"
    page.execute_script "window.firstDocument = true"

    eng = connect(@github, "eng")
    event = receive_event(@github, { eng => :queued }, body: '{"type":"invoice.paid"}')
    assert_selector ".line", text: /github\s+invoice\.paid/, wait: CATCH_UP
    assert_selector ".line-end", text: /eng\s+Queued/, wait: CATCH_UP

    eng.pause
    assert_selector ".list-item", text: /Paused · 1 held.*1 delivery waits here, and new events join it, each for up to 90 days\./m, wait: CATCH_UP
    assert_selector ".line-end", text: /eng\s+Paused/, wait: CATCH_UP
    eng.resume
    assert_selector ".line-end", text: /eng\s+On its way/, wait: CATCH_UP

    event.deliveries.sole.update!(status: :delivered)
    assert_selector ".line-end", text: /eng\s+Delivered/, wait: CATCH_UP
    assert page.evaluate_script("window.firstDocument")
  end

  test "a page that lost its stream catches up when it has it again, and so does one whose element moved" do
    sign_in_as users(:one)
    visit root_path
    read_again

    Event.insert!({ source_id: @github.id, headers: {}, body: '"missed"' })
    assert_no_selector ".line", text: "missed"
    read_again
    assert_selector ".line", text: "missed"
    assert_selector "turbo-cable-stream-source[connected]", visible: :all

    page.execute_script <<~JS
      const wire = document.querySelector(".wire")
      document.querySelector("turbo-cable-stream-source").setAttribute("connected", "")
      setTimeout(() => wire.parentElement.append(wire))
    JS
    arrives "after"
  end

  test "what a person types stays while events arrive, also after they left the field, and then finds one" do
    sign_in_as users(:one)
    receive_event(@github, body: '{"note":"needle"}')
    assert_selector ".line", text: "needle", wait: CATCH_UP

    # Without its controller, the field does not search by itself.
    page.execute_script "document.querySelector('.wire-filters').dataset.controller = ''"
    fill_in "Find in events", with: "need"
    arrives "haystack"
    assert_field "Find in events", with: "need", focused: true
    find("h1").click
    arrives "more hay"
    assert_field "Find in events", with: "need", focused: false

    page.execute_script "document.querySelector('.wire-filters').dataset.controller = 'filter'"
    find_field("Find in events").send_keys "le"
    assert_no_selector ".line", text: "hay"
    assert_selector ".line", text: "needle"
    assert_equal "needle", Rack::Utils.parse_query(URI(current_url).query)["find"]
  end

  test "a page that is slow to load still follows a wire that never rests, and is asked for less often" do
    sign_in_as users(:one)
    visit root_path
    slow_down 300
    page.execute_script <<~JS
      window.reads = []
      document.addEventListener("turbo:visit", () => reads.push({ asked: performance.now() }))
      document.addEventListener("turbo:load", () => {
        reads.at(-1).came = performance.now()
        document.title = `Read ${reads.length}`
      })
      setInterval(() => Turbo.renderStreamMessage('<turbo-stream action="refresh"></turbo-stream>'), 200)
    JS
    assert_title "Read 3", wait: CATCH_UP

    reads = page.evaluate_script("reads")
    before, after = reads.pluck("asked").each_cons(2).map { |asked, again| (again - asked).ceil }
    assert_operator before, :>=, 1000
    longest = 5 * (reads.first["came"] - reads.first["asked"]) + 2500 # A busy computer can stop for 2 s.
    assert_includes (5 * 300)..longest, after, "five times as long as the page took to load"
  end

  test "the page does not read itself again while a person leaves it, and is busy only then" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script "document.addEventListener('turbo:visit', () => setTimeout(() => document.title = `Busy: ${document.documentElement.ariaBusy}`))"
    slow_down 2500

    receive_event(@github)
    assert_title "Busy: null", wait: CATCH_UP
    click_on "Users"
    assert_title "Busy: true"
    receive_event(@github)

    assert_selector "h1", text: "Users", wait: 10
  end

  test "the page does not read itself again while what a person chose is on its way" do
    sign_in_as users(:one)
    visit root_path
    receive_event(@github)
    assert_selector ".line", count: 2, wait: CATCH_UP
    slow_down 2500

    find("[aria-label='How far back']").select "Last hour"
    page.execute_script "Turbo.session.pageBecameInteractive()" # as Turbo does once the last font of the first page is here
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

    assert_selector ".line", text: "after", wait: CATCH_UP
  end

  test "a person narrows the wire, opens an event, loads it again and comes back to the same wire" do
    failed = receive_event(@github, { connect(@github) => :failed }, body: '{"note":"broken"}')
    receive_event(sources(:shop), body: '{"note":"fine"}')
    sign_in_as users(:one)

    check "Needs attention"
    assert_no_selector ".line", text: "fine"
    find("[aria-label='How far back']").select "Last hour"
    assert_filters attention: 1, range: "hour"

    find(".line", text: "broken").find("a").click
    assert_selector "h1", text: "note broken"
    page.refresh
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
      slow_down 1500 if on_its_way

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

  test "a line stays where a person reads it or has the keyboard, while one above it grows and shrinks and more events arrive than a page has" do
    eng = connect(@github, "eng")
    fill_wire 20
    above = receive_event(@github, { eng => :queued })
    fill_wire 20
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)
    page.driver.browser.action.move_to_location(0, 0).perform # beside the lines
    page.execute_script "document.getElementById(arguments[0]).scrollIntoView(); scrollBy(0, 20)", "line_event_#{above.id}"

    assert_stays line_at(0) do
      above.deliveries.sole.update!(status: :failed, last_error: "The request to the endpoint failed. #{LONG_NAME}")
      assert_selector ".line-end", text: "Failed", wait: CATCH_UP
    end
    page.execute_script "scrollBy(0, -200)"
    page.execute_script "document.getElementById(arguments[0]).querySelector('a').focus({ preventScroll: true })", line = line_at(500)
    rest_mouse

    assert_stays line do
      above.deliveries.sole.update!(status: :delivered, last_error: nil)
      assert_selector ".line-end", text: "Delivered", wait: CATCH_UP
      fill_wire Wire::LONGEST
      receive_event(@github)
      assert_selector ".line", count: Wire::LONGEST, wait: CATCH_UP
    end
    assert_link "Back to the newest"
  end

  test "a line stays under the mouse of a person at the top, and opens, while what is above it goes and comes, and after postie settled it" do
    eng = connect(@github, "eng")
    receive_event(@github, { eng => :delivered }, at: 1.day.ago) # past the first message, whose guide would speak for the row
    event, *, failed = [ :retrying, :retrying, :failed ].map { receive_event(@github, { eng => it }) }
    sign_in_as users(:one)
    visit root_path(attention: 1)
    assert_selector ".list-item", text: "1 failed"
    point_at line = "line_event_#{event.id}"

    assert_stays line do
      failed.deliveries.sole.update!(status: :delivered)
      assert_no_selector ".list-item", text: "1 failed", wait: CATCH_UP
      event.deliveries.sole.update!(status: :delivered)
      2.times { |index| arrives "push #{index}", { eng => :retrying } }
    end
    page.driver.browser.action.click.perform

    assert_current_path event_path(event)
  end

  test "a row of what needs a person stays under their mouse, also one that rests, and says there what became of it" do
    eng, deploys, ops = %w[ eng deploys ops ].map { connect(@github, it) }
    receive_event(@github, { eng => :delivered }) # past the first message, whose guide would speak for the row
    waiting = receive_event(@github, { eng => :retrying })
    receive_event(@github, { ops => :queued }).then { ops.pause }
    sign_in_as users(:one)
    row = "wire_connection_#{eng.id}"
    page.driver.browser.action.move_to(find("##{row} .button").native).perform
    rest_mouse

    assert_stays "wire_connection_#{ops.id}" do
      waiting.deliveries.sole.update!(status: :delivered)
      assert_selector "##{row}", text: /Healthy\s+Events go out as they come\./, wait: CATCH_UP
    end

    page.driver.browser.action.move_by(1, 1).perform
    failure = assert_stays row do
      receive_event(@github, { deploys => :failed }).deliveries.sole.tap { assert_selector ".list-item", text: "1 failed", wait: CATCH_UP }
    end

    page.driver.browser.action.move_to(find_link("Edit deploys").native).perform
    read_again
    assert_no_selector "##{row}"
    page.execute_script "scrollTo(0, 0)"
    page.driver.browser.action.move_to(find_link("Edit deploys").native).perform
    assert_stays "wire_connection_#{ops.id}" do
      failure.reload.cause.dismiss(by: users(:two), failed_until: Time.current)
      assert_selector ".list-item", text: /deploys\s+Marked as not needed\./, wait: CATCH_UP
    end
  end

  test "a person goes back from an event to the place on the wire that they left" do
    fill_wire 70
    sign_in_as users(:one)
    page.execute_script "document.querySelector('.line:last-child').scrollIntoView({ block: 'center' })"
    line = line_at(400)

    assert_stays line do
      fill_wire 5
      click_on "Show older events"
      assert_selector ".line", count: 76
      read_again
      find("##{line} .line-link").click
      assert_link "Back to the wire"
      receive_event(@github, body: '{"note":"meanwhile"}')
      click_on "Back to the wire"
      assert_selector ".line", text: "meanwhile", wait: CATCH_UP
    end

    visit users_path
    visit event_path(line[/\d+/])
    click_on "Back to the wire"
    assert_selector ".line"
  end

  test "a person whose session ended while they read further down comes back to a wire that begins with the newest event" do
    fill_wire 20
    sign_in_as users(:one)
    page.execute_script "document.querySelector('.line:last-child').scrollIntoView()"
    Session.delete_all
    fill_wire Wire::LONGEST
    newest = receive_event(@github)
    assert_current_path new_session_path, wait: CATCH_UP

    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in"

    assert_selector "#line_event_#{newest.id}:first-child"
    assert_current_path root_path
  end

  test "a person at the top sees each event come in, also with a mouse that rests" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script "addEventListener('pointermove', (event) => window.lastMove = event)"
    point_at line_at(500)
    arrives "while the mouse points"
    assert_operator page.evaluate_script("scrollY"), :>, 0

    page.driver.browser.action.move_to(find(".wire-find").native).perform
    drifted = page.evaluate_script("scrollY")
    arrives "on the way to the filters"
    assert_equal drifted, page.evaluate_script("scrollY")

    rest_mouse
    # In Safari, a mouse that rests also moves when the page scrolls under it.
    page.execute_script "document.querySelector('.wire').dispatchEvent(new PointerEvent('pointermove', window.lastMove))"
    arrives "while the mouse rests"
    assert_equal 0, page.evaluate_script("scrollY")
    assert_selector ".line", count: 50
  end

  test "the count of failed deliveries leads the eye and the keyboard to the first row that says what to do, and Back to where a person was" do
    receive_event(@github, { connect(@github) => :delivered }) # past the first message, whose guide would stand above
    receive_event(@github, Array.new(6) { |index| connect(@github, "endpoint #{index}") }.index_with(:failed))
    fill_wire
    emulate(scheme: "light", width: 1280, touch: false)
    sign_in_as users(:one)
    page.execute_script "scrollTo(0, 900)"

    find(".shell-alarm").send_keys :enter
    assert_selector "#needs:focus", visible: :all
    read_again

    assert_equal [ 0, "needs" ], [ page.evaluate_script("scrollY"), page.active_element[:id] ]
    page.send_keys :tab
    assert_equal "Edit endpoint 0", page.active_element.text

    page.execute_script "document.addEventListener('turbo:load', () => document.title = 'Back', { once: true })"
    page.go_back
    assert_title "Back"
    assert_equal 900, page.evaluate_script("scrollY")
  end

  test "the navigation has one shape on every page, and room for its counts of trouble" do
    connection = connect(@github, "a connection with a long name")
    fill_wire 1280
    cause = Cause.behind(:setup, connection.destination)
    Delivery.insert_all!(@github.events.ids.last(1280).map { { event_id: it, connection_id: connection.id, status: "failed", next_attempt_at: Time.current, cause_id: cause.id } })
    12.times { |index| lose connection, "body.field#{index}" }
    sign_in_as users(:one)

    shapes = [ *PLACES, event_path(Event.last), edit_connection_path(connection) ].map do |path|
      visit path
      assert_selector ".shell-place[aria-current=page]", count: 1
      [ 320, 1279, 1280 ].map do |width|
        emulate(scheme: "light", width:, touch: false)
        assert_selector ".shell-alarm", text: "1,280 failed", normalize_ws: true
        assert_empty broken_counts, "#{path} at #{width}px"
        page.evaluate_script(<<~JS)
          [...document.querySelectorAll(".shell-alarm, .shell-nav, .shell-place")].map((element) => {
            const { x, y, width, height } = element.getBoundingClientRect()
            return [ x, y, width, height ].map(Math.round)
          })
        JS
      end
    end

    assert_equal 1, shapes.uniq.size, shapes.uniq.inspect
    alarms, navs = shapes.first.map { it.first(2) }.transpose
    assert_equal [ 320, 80 - 1, 240 - 1 ], navs.map(&:third), "as wide as the rail without its line"
    assert_equal 56 + 1, navs.first.last, "one row on a phone"
    assert_equal 56, alarms.second.third, "in the narrow rail"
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

  test "every place is in reach from the navigation of a phone" do
    emulate(scheme: "light", width: 320, touch: true)
    sign_in_as users(:one)

    { "Connect" => "Connect a source to a destination", "Targets" => "Destinations", "Sources" => "Sources", "Users" => "Users", "Account" => "Your account", "Wire" => "The wire" }.each do |place, title|
      within(".shell-nav") { click_on place }
      assert_selector "h1, h2", text: title
    end
  end

  private
    def fill_wire(count = 60)
      Event.insert_all!(Array.new(count) { { source_id: @github.id, headers: {}, body: "1" } })
    end

    # The counts of trouble in the navigation that take a second line, and the words with them.
    def broken_counts
      page.evaluate_script(<<~JS)
        [...document.querySelectorAll(".shell-alarm > *")].filter((element) => {
          const words = document.createRange()
          words.selectNodeContents(element)
          return new Set([...words.getClientRects()].map((rect) => Math.round(rect.top))).size > 1
        }).map((element) => element.textContent)
      JS
    end

    def arrives(note, outcomes = {})
      receive_event(@github, outcomes, body: { note: }.to_json)
      assert_selector ".line", text: note, wait: CATCH_UP
    end

    def assert_filters(**filters)
      assert_current_path "/?#{URI.encode_www_form({ source_id: "", attention: nil, find: "", range: "", **filters }.compact)}", wait: 10
    end

    # The first line that is whole below this height of the window.
    def line_at(height)
      assert_selector ".line"
      page.evaluate_script("[...document.querySelectorAll('.line')].find((line) => line.getBoundingClientRect().top > arguments[0]).id", height)
    end

    def point_at(line)
      page.driver.browser.action.move_to(find("##{line} .line-link").native).perform
    end

    # As if it did not move for a minute, and nobody pressed a key.
    def rest_mouse
      page.execute_script "const now = performance.now(); performance.now = () => now + 60_000"
    end

    def assert_stays(line)
      top = -> { page.evaluate_script("document.getElementById(arguments[0]).getBoundingClientRect().top", line) }
      before = top.call

      yield.tap { assert_in_delta before, top.call, 1 }
    end

    def slow_down(milliseconds)
      cdp "Network.enable"
      cdp "Network.emulateNetworkConditions", offline: false, latency: milliseconds, downloadThroughput: -1, uploadThroughput: -1
    end
end
