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
    assert_no_selector ".strip"
    page.execute_script "window.firstDocument = true"

    eng = connect(@github, "eng")
    event = receive_event(@github, { eng => :queued }, body: '{"type":"invoice.paid"}')
    assert_selector ".line", text: /github\s+invoice\.paid/, wait: CATCH_UP
    assert_selector ".line-end", text: /eng\s+Queued/, wait: CATCH_UP

    eng.pause
    assert_selector ".strip", text: /Paused\s+1 held.*1 delivery waits here, and new events join it, each for up to 90 days\./m, wait: CATCH_UP
    assert_selector ".line-end", text: /eng\s+Paused/, wait: CATCH_UP
    eng.resume
    assert_selector ".line-end", text: /eng\s+Queued/, wait: CATCH_UP

    event.deliveries.sole.update!(status: :delivered)
    assert_selector ".line-end", text: /eng\s+Delivered/, wait: CATCH_UP
    assert page.evaluate_script("window.firstDocument")
  end

  test "a page that lost its stream catches up when it has it again" do
    sign_in_as users(:one)
    visit root_path
    read_again

    Event.insert!({ source_id: @github.id, headers: {}, body: '"missed"' })
    assert_no_selector ".line", text: "missed"
    read_again

    assert_selector ".line", text: "missed"
  end

  test "a page still says that its stream is connected after it reads itself again" do
    sign_in_as users(:one)
    assert_selector "turbo-cable-stream-source[connected]", visible: :all

    read_again

    assert_selector "turbo-cable-stream-source[connected]", visible: :all
  end

  test "a page whose element moved still follows the wire" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script <<~JS
      const wire = document.querySelector(".wire")
      document.querySelector("turbo-cable-stream-source").setAttribute("connected", "")
      setTimeout(() => wire.parentElement.append(wire))
    JS

    arrives "after"
  end

  test "what a person types stays while events arrive, and then finds one" do
    sign_in_as users(:one)
    receive_event(@github, body: '{"note":"needle"}')
    assert_selector ".line", text: "needle", wait: CATCH_UP

    # Without its controller, the field does not search by itself.
    page.execute_script "document.querySelector('.wire-filters').dataset.controller = ''"
    fill_in "Find in events", with: "need"
    receive_event(@github, body: '{"note":"haystack"}')
    assert_selector ".line", text: "haystack", wait: CATCH_UP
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

  test "a page shows a change after a second, or after five times as long as it takes to load" do
    sign_in_as users(:one)
    visit root_path
    # Counts the reads that answer a signal. One that was on its way already answers none.
    page.execute_script <<~JS
      window.reads = []
      document.addEventListener("turbo:before-stream-render", () => window.heard ??= performance.now(), true)
      document.addEventListener("turbo:visit", () => window.asked = performance.now())
      document.addEventListener("turbo:load", () => {
        if (!(asked > window.heard)) return
        reads.push({ waited: Math.ceil(asked - heard), took: performance.now() - asked })
        window.heard = undefined
        document.title = `Read ${reads.length}`
      })
    JS

    latencies = [ 0, 300, 300 ]
    latencies.each.with_index(1) do |latency, count|
      slow_down latency
      arrives "event #{count}"
      assert_title "Read #{count}"
    end

    page.evaluate_script("reads").zip(latencies).each_cons(2) do |(before, latency), (after, _)|
      longest = [ 1000, 5 * before["took"] ].max + 2500 # A busy computer can stop for 2 s.
      assert_includes [ 1000, 5 * latency ].max..longest, after["waited"]
    end
  end

  test "the page does not read itself again while a person leaves it" do
    sign_in_as users(:one)
    visit root_path
    receive_event(@github)
    assert_selector ".line", count: 2, wait: CATCH_UP
    slow_down 2500

    receive_event(@github)
    click_on "Users"

    assert_selector "h1", text: "Users", wait: 10
  end

  test "the page does not read itself again while what a person chose is on its way" do
    sign_in_as users(:one)
    visit root_path
    receive_event(@github)
    assert_selector ".line", count: 2, wait: CATCH_UP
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

    assert_selector ".line", text: "after", wait: CATCH_UP
  end

  test "a page is busy while a person leaves it, and not while it reads itself again" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script "document.addEventListener('turbo:visit', () => setTimeout(() => document.title = `Busy: ${document.documentElement.ariaBusy}`))"
    slow_down 1500

    receive_event(@github)
    assert_title "Busy: null", wait: CATCH_UP
    click_on "Users"
    assert_title "Busy: true"
  end

  test "what a person typed stays while the page reads itself again, also after they left the field" do
    sign_in_as users(:one)
    visit root_path
    page.execute_script "document.querySelector('.wire-filters').dataset.controller = ''"
    fill_in "Find in events", with: "need"
    find("h1").click

    read_again

    assert_field "Find in events", with: "need"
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

  test "an event with many deliveries keeps room for its own words" do
    receive_event(@github, Array.new(8) { |index| connect(@github, "endpoint #{index}") }.index_with(:failed), name: "push")
    sign_in_as users(:one)

    assert_selector ".line", text: "push"
    assert_operator page.evaluate_script("document.querySelector('.line-words').offsetHeight"), :<, 30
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

  [ 1440, 320 ].each do |width|
    test "a line stays where a person reads it at #{width}px while events arrive and the line above it grows" do
      eng = connect(@github, "eng")
      fill_wire 20
      above = receive_event(@github, { eng => :queued })
      fill_wire 20
      emulate(scheme: "light", width:, touch: width < 768)
      sign_in_as users(:one)
      page.execute_script "document.getElementById(arguments[0]).scrollIntoView(); scrollBy(0, 20)", "line_event_#{above.id}"

      assert_stays line_at(0) do
        3.times { |index| arrives "push #{index}" }
        above.deliveries.sole.update!(status: :failed, last_error: "The request to the endpoint failed. #{LONG_NAME}")
        assert_selector ".line-end", text: "Failed", wait: CATCH_UP
      end
    end
  end

  test "a line stays under the mouse of a person at the top, and opens, while events come in above it" do
    fill_wire 4
    sign_in_as users(:one)
    line = line_at(250)
    point_at line

    assert_stays line do
      2.times { |index| arrives "push #{index}" }
      assert_equal "push 1", find(".line:first-child .line-words").text.split.last(2).join(" ")
    end
    page.driver.browser.action.click.perform

    assert_current_path event_path(line[/\d+/])
  end

  test "a line stays where the keyboard is" do
    fill_wire
    sign_in_as users(:one)
    page.driver.browser.action.move_to(find(".wire-header").native).perform
    page.execute_script "document.querySelector('.line:nth-child(3) a').focus()"

    assert_stays page.evaluate_script("document.activeElement.closest('.line').id") do
      arrives "above"
    end
    assert_selector ".line:nth-child(4) a:focus"
  end

  test "a line stays under the mouse of a person at the top when what is above it grows and shrinks" do
    eng = connect(@github, "eng")
    receive_event(@github, { eng => :delivered }, at: 1.day.ago) # past the first message, whose guide would speak for the card
    delivery = receive_event(@github, { eng => :queued }).deliveries.sole
    cause = Cause.behind(:setup, delivery.destination)
    sign_in_as users(:one)
    point_at line = line_at(250)

    assert_stays line do
      delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 404, response_body: "no_service")
      delivery.update!(status: :failed, cause:, last_error: LONG_NAME)
      assert_selector ".card.tone-danger", wait: CATCH_UP
      delivery.update!(status: :delivered, last_error: nil)
      assert_no_selector ".card.tone-danger", wait: CATCH_UP
    end
    delivery.update!(status: :failed, cause: Cause.behind(:setup, delivery.destination), last_error: LONG_NAME)
    assert_selector ".card.tone-danger", wait: CATCH_UP
    page.execute_script "scrollTo(0, 0)"
    point_at line = line_at(250)

    assert_stays line do
      delivery.update!(status: :delivered, last_error: nil)
      assert_no_selector ".card.tone-danger", wait: CATCH_UP
    end
  end

  test "the lines of a person at the end of the page stay when more events arrive than a page has" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script "scrollTo(0, document.documentElement.scrollHeight)"
    last = page.evaluate_script("[...document.querySelectorAll('.line')].at(-1).id")

    assert_stays last do
      fill_wire 70
      arrives "burst"
      assert_selector ".line", count: 121
      fill_wire 170
      receive_event(@github)
      assert_selector ".line", count: Wire::LONGEST, wait: CATCH_UP
    end
    assert_link "Back to the newest"
  end

  test "a line stays where a person scrolled back up to, also with a mouse that rests" do
    fill_wire
    sign_in_as users(:one)
    point_at line_at(500)
    fill_wire 20
    arrives "while the mouse points"
    page.execute_script "scrollBy(0, -300)"
    assert_operator page.evaluate_script("scrollY"), :>, 0

    assert_stays line_at(500) do
      rest_mouse
      arrives "while the mouse rests"
    end
  end

  test "a line stays under a mouse that rests when a line above it on the screen grows" do
    fill_wire 40
    above = receive_event(@github, { connect(@github, "eng") => :queued })
    fill_wire 9
    sign_in_as users(:one)
    page.execute_script "document.getElementById(arguments[0]).scrollIntoView(); scrollBy(0, -200)", "line_event_#{above.id}"
    assert_equal 200, page.evaluate_script("document.getElementById(arguments[0]).getBoundingClientRect().top", "line_event_#{above.id}").round
    point_at line = line_at(500)
    rest_mouse

    assert_stays line do
      above.deliveries.sole.update!(status: :failed, last_error: LONG_NAME * 3)
      assert_selector ".line-end", text: "Failed", wait: CATCH_UP
    end
  end

  {
    "nothing changed" => -> { },
    "the page read itself again" => -> { read_again },
    "older events came" => -> { click_on "Show older events"; assert_selector ".line", count: 71 },
    "a person chose a filter" => -> { choose "github"; assert_filters source_id: @github.id }
  }.each do |change, act|
    test "a person goes back from an event to the same place after #{change}" do
      fill_wire 70
      sign_in_as users(:one)
      page.execute_script "document.querySelector('.line:last-child').scrollIntoView({ block: 'center' })"
      instance_exec(&act)
      line = line_at(400)

      assert_stays line do
        find("##{line} .line-link").click
        assert_selector "h1", text: "Event"
        receive_event(@github, body: '{"note":"meanwhile"}')
        page.go_back
        assert_selector ".line", text: "meanwhile", wait: CATCH_UP
      end
    end
  end

  test "the button of an event goes back to the place on the wire that a person came from" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script "document.querySelector('.line:last-child').scrollIntoView({ block: 'center' })"
    line = line_at(400)

    assert_stays line do
      find("##{line} .line-link").click
      click_on "Back to the wire"
      assert_selector "##{line}"
    end

    visit users_path
    visit event_path(line[/\d+/])
    click_on "Back to the wire"
    assert_selector ".line"
  end

  test "the button of an event goes back to the filters of a person, also after the event loaded again" do
    failed = receive_event(@github, { connect(@github) => :failed })
    sign_in_as users(:one)
    visit root_path(attention: 1)
    find(".line-link").click
    assert_selector "h1", text: "Event #{failed.id}"
    page.refresh

    click_on "Back to the wire"

    assert_current_path root_path(attention: 1)
    assert_selector ".line", count: 1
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

  test "a settled line stays under the mouse on a wire of what needs attention" do
    eng = connect(@github, "eng")
    shop = receive_event(sources(:shop), { connect(sources(:shop)) => :retrying })
    lines = Array.new(3) { receive_event(@github, { eng => :retrying }) }
    sign_in_as users(:one)
    visit root_path(attention: 1)
    point_at line = "line_event_#{lines[1].id}"

    assert_stays line do
      lines[1].deliveries.sole.update!(status: :delivered)
      arrives "other", { eng => :retrying }
    end
    choose "shop"
    assert_filters source_id: sources(:shop).id, attention: 1
    assert_equal [ "line_event_#{shop.id}" ], all(".line").pluck("id")
  end

  test "a line stays when events arrive while older ones are on their way" do
    fill_wire 70
    sign_in_as users(:one)
    page.execute_script "scrollTo(0, document.documentElement.scrollHeight)"
    line = line_at(400)
    slow_down 1500

    assert_stays line do
      click_on "Show older events"
      assert_selector "html[aria-busy]"
      fill_wire 5
      assert_selector ".line", count: 76, wait: 10
    end
  end

  test "a person at the top sees each event come in, also with a mouse that rests" do
    fill_wire
    sign_in_as users(:one)
    point_at line_at(500)
    arrives "while the mouse points"
    assert_operator page.evaluate_script("scrollY"), :>, 0

    page.driver.browser.action.move_to(find(".wire-find").native).perform
    drifted = page.evaluate_script("scrollY")
    arrives "on the way to the filters"
    assert_equal drifted, page.evaluate_script("scrollY")

    rest_mouse
    arrives "while the mouse rests"
    assert_equal 0, page.evaluate_script("scrollY")
    assert_selector ".line", count: 50
  end

  test "a mouse rests also where a browser says that it moved when the page scrolls under it" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script <<~JS
      addEventListener("pointermove", (event) => { if (event.isTrusted) window.lastMove = event })
      addEventListener("scroll", () => window.lastMove?.target.dispatchEvent(new PointerEvent("pointermove", { bubbles: true, screenX: lastMove.screenX, screenY: lastMove.screenY })))
    JS
    point_at line_at(500)
    arrives "while the mouse points"
    rest_mouse
    page.execute_script "dispatchEvent(new Event('scroll'))"

    arrives "while the mouse rests"
    assert_equal 0, page.evaluate_script("scrollY")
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

  test "the count of failed deliveries leads the eye and the keyboard to the failed events, and Back to where a person was" do
    failed = receive_event(@github, Array.new(6) { |index| connect(@github, "endpoint #{index}") }.index_with(:failed))
    fill_wire
    emulate(scheme: "light", width: 1280, touch: false)
    sign_in_as users(:one)
    page.execute_script "scrollTo(0, 200)"

    find(".shell-alarm").send_keys :enter
    assert_selector ".line", count: 1
    read_again

    line = "document.getElementById('line_event_#{failed.id}')"
    assert page.evaluate_script("#{line}.getBoundingClientRect().top >= 0 && #{line}.getBoundingClientRect().bottom <= innerHeight")
    assert_equal "events", page.active_element[:id]
    page.send_keys :tab
    assert page.evaluate_script("#{line}.contains(document.activeElement)")

    page.go_back
    assert_selector ".line", count: 50
    assert_equal 200, page.evaluate_script("scrollY")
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
      assert_selector "h1, h2", text: title
    end
  end

  test "the navigation keeps each count of trouble on one line" do
    connection = connect(@github, "a connection with a long name")
    12.times { |index| connection.lost_fields.create!(path: "body.field#{index}", read_as: [ "text" ], topics: [ "push" ], since: 3.hours.ago, last_had_id: 1, last_event_id: 1) }
    emulate(scheme: "light", width: 1440, touch: false)
    sign_in_as users(:one)

    assert_selector ".shell-alarm", text: /12\s+fields gone/
    assert_selector ".shell-need", text: "12 fields gone"
    lines = page.evaluate_script(<<~JS)
      [ ...document.querySelectorAll(".shell-alarm > *, .shell-need-count") ].map((element) => {
        const range = document.createRange()
        range.selectNodeContents(element)
        return [ element.textContent.trim(), new Set([ ...range.getClientRects() ].map((rect) => Math.round(rect.top))).size ]
      })
    JS
    assert_equal [ [ "", 1 ], [ "12", 1 ], [ "fields gone", 1 ], [ "Show them", 1 ], [ "12 fields gone", 1 ] ], lines
    assert page.evaluate_script("[ ...document.querySelectorAll('.shell-alarm, .shell-need') ].every((element) => element.scrollWidth <= element.clientWidth)")
  end

  private
    def fill_wire(count = 60)
      Event.insert_all!(Array.new(count) { { source_id: @github.id, headers: {}, body: "1" } })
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

    # As if it did not move for a minute.
    def rest_mouse
      page.execute_script "const now = performance.now(); performance.now = () => now + 60_000"
    end

    def assert_stays(line)
      top = -> { page.evaluate_script("document.getElementById(arguments[0]).getBoundingClientRect().top", line) }
      before = top.call
      yield

      assert_in_delta before, top.call, 1
    end

    def slow_down(milliseconds)
      cdp "Network.enable"
      cdp "Network.emulateNetworkConditions", offline: false, latency: milliseconds, downloadThroughput: -1, uploadThroughput: -1
    end
end
