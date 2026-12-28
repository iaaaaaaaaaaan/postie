require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class WirePageTest < ApplicationSystemTestCase
  include DeliveryTestHelper
  include DesignAudit
  include LivePageTestHelper

  LONG_NAME = "Überwachung der Zahlungsabwicklung für sämtliche Geschäftskunden #{"señal" * 12}"

  setup { @github = sources(:github) }
  teardown { cdp "Network.disable" }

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
      eng.pause
      deploys.destination.update!(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable")
      50.times { receive_event(@github, at: 1.day.ago) }
      Source.find_each { |source| source.receive(Webhook.new(body: "hello")) }
      @github.refused_requests.update_all(passes: true)

      visit wire_path
      assert_link "Show older events"
      assert_design "wire #{label}"

      visit wire_path(before: Event.maximum(:id), attention: 1, source_id: @github.id, find: "backoff")
      assert_link "Back to the newest"
      assert_design "wire #{label}, filtered"

      visit wire_path(find: LONG_NAME * 2)
      assert_link "Clear the search"
      assert_design "wire #{label}, nothing found"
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
    assert_selector ".list-item", text: /Paused · 1 held.*1 delivery waits here, and new events join it, each for up to 30 days\./m, wait: CATCH_UP
    assert_selector ".line-end", text: /eng\s+Paused/, wait: CATCH_UP
    eng.resume
    assert_selector ".line-end", text: /eng\s+Queued/, wait: CATCH_UP

    event.deliveries.sole.update!(status: :delivered)
    assert_selector ".line-end", text: /eng\s+Delivered/, wait: CATCH_UP
    assert page.evaluate_script("window.firstDocument")
  end

  test "a page shows what nobody told it of, and follows a wire that never rests" do
    sign_in_as users(:one)
    arrives "told"
    Event.insert!({ source_id: @github.id, headers: {}, body: '"untold"' })
    assert_selector ".line", text: "untold", wait: CATCH_UP

    signals = Thread.new do
      loop do
        OpenPages.refresh { projects(:main) }
        sleep 0.05
      end
    end
    arrives "in between"
  ensure
    signals&.kill&.join # which raises what stopped it before
  end

  test "what a person chose goes through when the page is about to refresh" do
    sign_in_as users(:one)
    visit wire_path
    slow_down 2500

    page.execute_script <<~JS
      const range = document.querySelector("[aria-label='How far back']")
      Turbo.renderStreamMessage('<turbo-stream action="refresh" method="morph" scroll="preserve"></turbo-stream>')
      range.value = "hour"
      range.dispatchEvent(new Event("change", { bubbles: true }))
    JS

    assert_filters range: "hour"
  end

  test "a page that nobody looks at rests, and catches up when somebody does" do
    sign_in_as users(:one)
    visit wire_path
    arrives "before"

    show_page false
    assert_rests { receive_event(@github, body: '{"note":"meanwhile"}') }
    show_page true

    assert_selector ".line", text: "meanwhile", wait: 2
  end

  test "in Safari before 27, the wire rests while a person reads further down, and catches up at the top" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script <<~JS
      CSS.supports = () => false
      document.querySelector(".line:nth-child(10)").scrollIntoView()
    JS

    assert_rests { receive_event(@github, body: '{"note":"meanwhile"}') }
    page.execute_script "scrollTo(0, 0)"

    assert_selector ".line", text: "meanwhile", wait: CATCH_UP
  end

  test "a search has all that a person typed, also while the answer to its first letters comes" do
    receive_event(@github, body: '{"note":"beat 1"}')
    receive_event(@github, body: '{"note":"beat 2"}')
    sign_in_as users(:one)
    has_typed = Queue.new
    answer_late = ->(payload) { has_typed.pop if payload[:request].params[:find] == "beat" }

    as_starts "process_action.action_controller", answer_late do
      find_field("Find in events").send_keys "beat"
      assert_selector ".wire-filters[aria-busy]"
      find_field("Find in events").send_keys " 2"
      has_typed.close

      assert_selector ".line", count: 1, text: "beat 2"
      assert_filters find: "beat 2"
    end
  ensure
    has_typed&.close
  end

  { "before the first one leaves" => false, "while the first one is on its way" => true }.each do |moment, on_its_way|
    test "a person who uses one filter after another #{moment} gets both" do
      receive_event(@github, body: '{"note":"beat 1"}')
      receive_event(@github, body: '{"note":"other"}')
      receive_event(sources(:shop), body: '{"note":"beat 2"}')
      sign_in_as users(:one)
      visit wire_path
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

  test "a line stays where a person reads it while events come in above" do
    fill_wire
    sign_in_as users(:one)
    page.execute_script "document.querySelector('.line:nth-child(10)').scrollIntoView()"

    assert_stays line_at(100) do
      2.times { |number| arrives "above #{number}" }
    end
  end

  test "a button stays under the mouse that is on it, and the page catches up once the mouse is elsewhere" do
    eng, ops = connect(@github, "eng"), connect(@github, "ops")
    receive_event(@github, { eng => :delivered }) # past the first message, whose guide would speak for the row
    failed = receive_event(@github, { eng => :failed }).deliveries.sole
    ops.pause
    sign_in_as users(:one)
    find_button("Resume").hover

    assert_stays "wire_connection_#{ops.id}" do
      failed.cause.dismiss(by: users(:two), failed_until: Time.current)
      refresh_page
      assert_selector "#cause_#{failed.cause_id}"
    end

    find(".shell-place[aria-current=page]").hover
    assert_no_selector "#cause_#{failed.cause_id}", wait: CATCH_UP
  end

  test "a mouse that keeps moving on a button holds news back for ten seconds at most" do
    connect(@github, "ops").pause
    sign_in_as users(:one)
    resume = find_button("Resume")
    resume.hover
    receive_event(@github, body: '{"note":"meanwhile"}')
    refresh_page
    pass_time 5.seconds
    refresh_page
    assert_no_selector ".line", text: "meanwhile"

    pass_time 5.seconds
    page.driver.browser.action.move_to(resume.native, 2, 2).perform
    refresh_page

    assert_selector ".line", text: "meanwhile"
  end

  test "a double click on a button that goes with its row presses nothing in the next one" do
    connections = %w[ eng ops ].map { |name| connect(@github, name) }
    connections.each { |connection| lose connection, "body.number" }
    receive_event(@github, { connections.first => :delivered }) # past the first message
    sign_in_as users(:one)
    button = find("#lost_fields_connection_#{connections.first.id}").find_button("Got it")
    x, y = button.evaluate_script("(({ x, y, width, height }) => [ x + width / 2, y + height / 2 ])(this.getBoundingClientRect())")

    press_at(x, y, count: 1)
    assert_no_selector "#lost_fields_connection_#{connections.first.id}"
    press_at(x, y, count: 2)

    refresh_page
    assert_selector "#lost_fields_connection_#{connections.second.id}"
    assert_equal [ connections.second ], LostField.open.map(&:connection)
  end

  test "what came of a press shows while the mouse rests on the button" do
    connection = connect(@github)
    sign_in_as users(:one)
    visit source_path(@github)
    have_whole_answers

    click_on "Send a sample"
    assert_text "Sent a sample."
    Delivery.find_by!(connection:).update!(status: :delivered, delivered_at: Time.current)

    assert_selector ".line-end", text: "Delivered", wait: CATCH_UP
  end

  test "a person goes back from an event to the place on the wire that they left" do
    fill_wire 70
    sign_in_as users(:one)
    click_on "Show older events"
    assert_selector ".line", count: 71
    page.execute_script "document.querySelector('.line:nth-child(60)').scrollIntoView()"
    line = line_at(100)
    refresh_page

    [ -> { page.go_back }, -> { click_on "Back to the wire" } ].each do |go_back|
      assert_stays line do
        find("##{line} .line-link").click
        assert_link "Back to the wire"
        refresh_page
        go_back.call
        assert_selector ".line", count: 71
      end
    end

    visit users_path
    visit event_path(line[/\d+/])
    click_on "Back to the wire"
    assert_selector ".line"
  end

  test "an open page stays as it is while postie restarts, and catches up afterwards" do
    sign_in_as users(:one)
    visit wire_path
    out_of_order = ->(payload) { raise ActionController::NotImplemented if payload[:controller] == "WireController" }

    as_starts("process_action.action_controller", out_of_order) { refresh_page }
    assert_selector ".line"

    cdp "Network.enable"
    cdp "Network.setBlockedURLs", urls: [ page.current_url ]
    refresh_page
    assert_selector ".line"

    cdp "Network.setBlockedURLs", urls: []
    arrives "afterwards"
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
    refresh_page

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
    failed = {
      connection_id: connection.id,
      destination_id: connection.destination_id,
      status: "failed",
      next_attempt_at: Time.current,
      give_up_at: 3.days.from_now,
      cause_id: cause.id
    }
    Delivery.insert_all!(@github.events.ids.last(1280).map { |event_id| { event_id:, **failed } })
    12.times { |index| lose connection, "body.field#{index}" }
    sign_in_as users(:one)

    places = [ wire_path, connections_path, destinations_path, sources_path, users_path, account_path ]
    shapes = [ *places, event_path(Event.last), edit_connection_path(connection) ].map do |path|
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
    assert shapes.first.first.all? { |_, _, width, height| [ width, height ].all?(&:positive?) }, "every place shows on a phone"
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
      all = { source_id: "", attention: nil, find: "", range: "", **filters }.compact
      assert_current_path "#{wire_path}?#{URI.encode_www_form(all)}", wait: 10
    end

    # The first line that is whole below this height of the window.
    def line_at(height)
      assert_selector ".line"
      page.evaluate_script("[...document.querySelectorAll('.line')].find((line) => line.getBoundingClientRect().top > arguments[0]).id", height)
    end

    def assert_stays(line)
      top = -> { page.evaluate_script("document.getElementById(arguments[0]).getBoundingClientRect().top", line) }
      before = top.call

      yield.tap { assert_in_delta before, top.call, 1 }
    end

    def show_page(visible)
      page.execute_script <<~JS, !visible
        Object.defineProperty(document, "hidden", { value: arguments[0], configurable: true })
        document.dispatchEvent(new Event("visibilitychange", { bubbles: true }))
      JS
    end

    # Longer than a signal takes.
    def assert_rests
      lines = page.evaluate_script("document.querySelector('.lines').textContent")
      yield
      sleep 2
      assert_equal lines, page.evaluate_script("document.querySelector('.lines').textContent")
    end

    def pass_time(duration)
      page.execute_script <<~JS, duration.in_milliseconds
        const now = performance.now() + arguments[0]
        performance.now = () => now
      JS
    end

    # As Safari often does, the browser has all of an answer once it begins.
    def have_whole_answers
      page.execute_script <<~JS
        addEventListener("turbo:before-fetch-request", ({ detail }) => {
          const response = fetch(detail.url, detail.fetchOptions).then(async (response) => {
            const page = await response.text()
            return Object.assign(response, { clone: () => ({ text: () => page }) })
          })
          detail.fetchRequest = { response }
        })
      JS
    end

    def press_at(x, y, count:)
      %w[ mousePressed mouseReleased ].each do |type|
        cdp "Input.dispatchMouseEvent", type:, x:, y:, button: "left", clickCount: count
      end
    end

    def slow_down(milliseconds)
      cdp "Network.enable"
      cdp "Network.emulateNetworkConditions", offline: false, latency: milliseconds, downloadThroughput: -1, uploadThroughput: -1
    end
end
