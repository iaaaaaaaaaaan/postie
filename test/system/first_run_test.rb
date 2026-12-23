require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/endpoint_test_helper"
require "test_helpers/fake_slack"

class FirstRunSystemTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit, EndpointTestHelper

  setup do
    [ Event, Connection, Destination, Source ].each(&:delete_all)
    @slack = FakeSlack.new
  end

  teardown do
    stop_emulating
    @slack.stop
  end

  test "a person gets from an empty postie to a first message, and the wire moves on by itself when something arrives" do
    sign_in_as users(:one)
    assert_selector "h1", text: "What should postie listen to?"
    click_on "Stripe"
    assert_selector "h1", text: "Send a webhook here"
    assert_text "paste this URL as the Endpoint URL"

    page.execute_script "window.firstDocument = true"
    source = Source.sole
    source.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))
    assert_selector ".beacon", text: "invoice.paid from Stripe is here", wait: 10
    assert page.evaluate_script("window.firstDocument")

    click_on "Slack"
    assert_field "Name", with: "Slack"
    fill_in "Name", with: "billing"
    fill_in "Webhook URL", with: "#{@slack.url}/services/billing"
    click_on "Create destination"
    assert_text "click Send test to see it arrive"
    assert_select "Destination", selected: "billing"
    click_on "Send test"
    assert_selector "[data-test=send]", text: "Test delivered"
    click_on "Create connection"

    assert_selector ".beacon", text: "Stripe is connected to billing"
    page.execute_script "window.firstDocument = true"
    click_on "Send it now"
    assert_selector "h1", text: "The first message is on its way"
    deliver
    assert_selector "h1", text: "billing has your first message", wait: 10
    assert_text "Slack answered 200 OK"
    assert page.evaluate_script("window.firstDocument")

    tested, sent = Array.new(2) { @slack.messages.pop(true) }
    assert_equal tested, sent

    page.refresh
    assert_selector "h1", text: "billing has your first message"
  end

  { 1280 => 900, 360 => 800 }.each do |width, height|
    test "the scene of a first run holds its place from the first webhook to the first message at #{width}px" do
      cdp "Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: width < 500
      sign_in_as users(:one)
      click_on "Stripe"
      assert_selector "h1", text: "Send a webhook here"
      places = places_of_scene

      Source.sole.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))
      assert_step "Where should it go?", places
      page.refresh
      assert_step "Where should it go?", places

      click_on "Slack"
      fill_in "Name", with: "billing"
      fill_in "Webhook URL", with: "#{@slack.url}/status/404"
      click_on "Create destination"
      assert_text "Created billing."
      click_on "Create connection"
      assert_step "Send the first message", places

      click_on "Send it now"
      assert_step "The first message is on its way", places
      deliver
      assert_step "billing did not take the message", places

      click_on "Edit billing"
      fill_in "Webhook URL", with: "#{@slack.url}/services/billing"
      click_on "Save"
      assert_step "billing did not take the message", places, notice: "Updated billing."

      click_on "Send a sample"
      assert_step "The first message is on its way", places
      deliver
      assert_step "billing has your first message", places
    end
  end

  test "the mark of a first run moves from each step to the next, but for a person who wants less motion, and the status under it stays one element" do
    [ "no-preference", "reduce" ].each do |motion|
      [ Event, Connection, Destination, Source ].each(&:delete_all)
      cdp "Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: motion } ]
      source = Source.create!(name: "Shop orders")
      sign_in_as users(:one)
      assert_selector "h1", text: "Send a webhook here"
      watch_mark

      receive_event(source)
      assert_mark_moved "Where should it go?", motion
      connect(source, "Team chat")
      assert_mark_moved "Send the first message", motion
      click_on "Send it now"
      assert_mark_moved "The first message is on its way", motion
      Delivery.sole.update!(status: :delivered, delivered_at: Time.current)
      assert_mark_moved "Team chat has your first message", motion
      click_on "Sign out"
    end
  end

  # With a name of its own, with that of its service, and with the one that the first event gives it, all too long for a line.
  { { name: "Shop orders in production" } => 390, { name: "Amazon SNS", kind: "sns" } => 320, { name: Source::FIRST_NAME } => 360 }.each do |attributes, width|
    test "the first event of #{attributes[:name]} moves nothing on a phone, neither as a webhook nor as a paste" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      body = JSON.generate(hello: "postie")

      [ ->(source) { source.receive(Webhook.new(body:)) }, ->(_) { paste body } ].each do |arrive|
        [ Event, Source ].each(&:delete_all)
        source = Source.create!(attributes)
        visit root_path
        assert_selector "h1", text: "Send a webhook here"
        places = places_of_scene

        arrive.call(source)

        assert_step "Where should it go?", places
      end
    end
  end

  test "the line under the mark loses the end of a name only where it is too long, and never its words" do
    source = Source.create!(name: "Stripe", kind: "stripe")
    event = receive_event(source, name: "payment_intent.succeeded")
    sign_in_as users(:one)
    assert_equal({ 320 => [ "payment_intent.succeeded" ], 360 => [], 640 => [] }, names_cut_at(320, 360, 640))

    event.deliveries.create!(connection: connect(source, "Production alerts"))
    visit root_path
    assert_equal({ 320 => [ "payment_intent.succeeded", "Production alerts" ], 375 => [ "payment_intent.succeeded" ], 480 => [] }, names_cut_at(320, 375, 480))

    event.update!(name: "Rotate the certificates of staging and production this week")
    visit root_path
    assert_equal({ 390 => [ event.name ], 1280 => [] }, names_cut_at(390, 1280))
  end

  [ [ 390, 664 ], [ 390, 844 ], [ 1280, 720 ] ].each do |width, height|
    test "the next step shows from its top at #{width}x#{height} to a person who was further down in the step before" do
      Source.create!(name: "Shop orders", kind: "stripe")
      cdp "Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: width < 500
      sign_in_as users(:one)

      [ "document.querySelector('.beacon h1').scrollIntoView()", "scrollTo(0, document.documentElement.scrollHeight)" ].each do |further_down|
        Event.delete_all
        visit root_path
        assert_selector "h1", text: "Send a webhook here"
        page.execute_script further_down
        assert_operator page.evaluate_script("scrollY"), :>, 0

        paste JSON.generate(id: "evt_1", object: "event", type: "invoice.paid")

        assert_selector "h1", text: "Where should it go?"
        assert_equal 0, page.evaluate_script("scrollY"), further_down
      end
    end
  end

  { "reads what went wrong" => "scrollTo(0, 150)",
    "types in the search below" => "document.querySelector('#wire-find').scrollIntoView({ block: 'end' }); document.querySelector('#wire-find').focus()" }.each do |does, start|
    test "a person who #{does} stays there while webhooks come in after a first message that failed" do
      source = Source.create!(name: "GitHub", kind: "github")
      connection = connect(source)
      receive_event(source, { connection => :failed })
      cdp "Emulation.setDeviceMetricsOverride", width: 1280, height: 480, deviceScaleFactor: 1, mobile: false
      sign_in_as users(:one)
      assert_selector "h1", text: "deploys did not take the message"
      page.execute_script start
      place = page.evaluate_script("scrollY")
      assert_operator place, :>, 0

      delivery = receive_event(source, { connection => :queued }).deliveries.sole
      assert_selector "h1", text: "The first message is on its way", wait: 10
      assert_equal place, page.evaluate_script("scrollY")

      delivery.update!(status: :delivered, delivered_at: Time.current)
      assert_selector "h1", text: "deploys has your first message", wait: 10
      assert_equal (does.start_with?("types") ? place : 0), page.evaluate_script("scrollY")
    end
  end

  test "a person who goes Back to each form has one of each, with their own message, and Slack gets each message once" do
    source = source_with_an_event
    sign_in_as users(:one)
    click_on "Slack"

    2.times do |time|
      create_destination
      assert_text "Created billing."
      assert_equal [ "billing" ], find_field("Destination").all("option").map(&:text)
      page.go_back if time.zero?
    end
    find("[aria-label='Message text']", match: :first).send_keys :end, "says "
    assert_selector ".output-message-body", text: "Stripe says invoice.paid"
    click_on "Create connection"

    assert_selector ".beacon", text: "Stripe is connected to billing"
    page.go_back
    assert_selector "h1", text: "Edit connection"
    assert_selector ".output-message-body", text: "Stripe says invoice.paid"
    click_on "Save"
    assert_selector ".beacon", text: "Stripe is connected to billing"

    source.receive(Webhook.new(body: { id: "evt_2", object: "event", type: "invoice.payment_failed" }.to_json))
    deliver
    assert_equal [ "Stripe says invoice.payment_failed · evt_2" ], messages
  end

  test "a person who reloads before the answer to each form, and sends it again, has one of each, and Slack gets each message once" do
    source = source_with_an_event
    sign_in_as users(:one)
    click_on "Slack"
    fill_in_destination
    reload_before_the_answer_to("Create destination") { Destination.count }
    create_destination
    assert_text "Created billing."
    assert_equal [ "billing" ], find_field("Destination").all("option").map(&:text)

    reload_before_the_answer_to("Create connection") { Connection.count }
    page.refresh # The page before can be from before there was a connection.
    click_on "Save"
    assert_selector ".beacon", text: "Stripe is connected to billing"

    source.receive(Webhook.new(body: { id: "evt_2", object: "event", type: "invoice.payment_failed" }.to_json))
    deliver
    assert_equal [ "Stripe invoice.payment_failed · evt_2" ], messages
  end

  test "the wire says by itself that a connection is about to go, that it stays, and that it went" do
    source = Source.create!(name: "Shop orders")
    receive_event(source)
    connection = connect(source, "Team chat")
    sign_in_as users(:one)
    assert_selector ".beacon", text: "Shop orders is connected to Team chat"
    page.execute_script "window.firstDocument = true"

    connection.delete_later
    assert_selector "h1", text: "Where should it go?", wait: 10
    assert_no_text "from now on"

    Change::Undo.new(Change.last, by: users(:two)).run
    assert_selector ".beacon", text: "Shop orders is connected to Team chat", wait: 10

    connection.delete_later
    assert_selector "h1", text: "Where should it go?", wait: 10
    Change.last.update_columns(deletes_at: 1.second.ago)
    Change.last.finish_deletion
    assert_selector "h1", text: "Where should it go?"
    assert_selector ".beacon a", text: "Team chat", wait: 10

    source.delete_later
    assert_no_selector ".beacon", wait: 10
    assert_no_text "is connected to"
    Change.last.update_columns(deletes_at: 1.second.ago)
    Change.last.finish_deletion
    assert_selector "h1", text: "What should postie listen to?", wait: 10
    assert page.evaluate_script("window.firstDocument")
  end

  test "a person whose service sends no webhooks gets to a first message with the newest item at its URL" do
    site = start_endpoint { [ 200, {}, [ JSON.generate([ { id: 2, title: "Version 2" }, { id: 1, title: "Version 1" } ]) ] ] }
    sign_in_as users(:one)
    click_on "Watch a URL"
    fill_in "URL", with: site.url
    fill_in "Name", with: "Releases"
    click_on "See what is there"
    click_on "Watch it"

    assert_selector "h1", text: "The next new item shows up here"
    assert_text "Found 2 items. postie will send only new ones."
    click_on "Send the newest item"
    assert_selector ".beacon", text: "Version 2 from Releases is here"

    click_on "Slack"
    fill_in "Webhook URL", with: "#{@slack.url}/services/releases"
    click_on "Create destination"
    assert_select "Source", selected: "Releases"
    click_on "Create connection"
    click_on "Send it now"
    assert_selector "h1", text: "The first message is on its way"
    deliver
    assert_selector "h1", text: "Slack has your first message", wait: 10
    assert_no_text "This event was a sample."
  end

  test "a first message that does not arrive leads to what to change, and a sample then gets through" do
    source = Source.create!(name: "GitHub", kind: "github")
    destination = Destination::Slack.create!(name: "deploys", webhook_url: "#{@slack.url}/status/404")
    Connection.create!(source:, destination:, transform: sending("Hello"))
    sign_in_as users(:one)
    click_on "Send a sample"
    assert_selector "h1", text: "The first message is on its way"
    deliver

    assert_selector "h1", text: "deploys did not take the message", wait: 10
    assert_selector ".beacon", text: "Slack answered 404 Not Found"
    click_on "Edit deploys"
    assert_selector "h1", text: "Edit destination"
    fill_in "Webhook URL", with: "#{@slack.url}/services/deploys"
    click_on "Save"

    assert_text "Updated deploys."
    click_on "Send a sample"
    assert_selector "h1", text: "The first message is on its way"
    deliver
    assert_selector "h1", text: "deploys has your first message", wait: 10
    assert_text "This event was a sample."
  end

  test "a sender that checks the URL shows on the wire that waits for it" do
    sign_in_as users(:one)
    click_on "Dropbox"
    assert_selector "h1", text: "Send a webhook here"

    Source.sole.receive(Webhook.new(request_method: "GET", query_string: "challenge=1"))

    assert_selector ".beacon .alert", text: "Dropbox checked this URL", wait: 10
  end

  test "a person who picked the wrong service picks another at the same URL, which Back and a reload keep" do
    sign_in_as users(:one)
    click_on "Stripe"
    assert_selector "h1", text: "Send a webhook here"
    url = find(".code-block", text: "/hooks/", match: :first).find("code").text

    find(".beacon-waits").click
    click_on "GitHub"
    assert_text "Listening for the first webhook from GitHub"
    assert_no_selector "#flash-notice"
    assert_text "In the settings of a repository on GitHub, open Webhooks"

    page.refresh
    assert_text "Listening for the first webhook from GitHub"
    click_on "Name, signature check and more"
    assert_selector "h1", text: "GitHub"
    page.go_back
    assert_text "Listening for the first webhook from GitHub"

    choose_again "Not GitHub?", "Something else"
    assert_selector "[role=status]", exact_text: "Listening for the first webhook"
    choose_again "Pick the service", "Meta"
    assert_selector ".code-block", text: "Verify token"
    assert_equal url, find(".code-block", text: "/hooks/", match: :first).find("code").text
    assert_equal "Meta", Source.sole.name
  end

  test "a person picks another service with the keyboard, and goes on from there" do
    Source.create!(name: "Stripe", kind: "stripe")
    sign_in_as users(:one)
    summary = find("summary", text: "Not Stripe?")

    summary.send_keys :enter
    summary.send_keys :tab
    page.driver.browser.switch_to.active_element.send_keys :enter

    assert_text "Listening for the first webhook from GitHub"
    assert_no_selector ".menu-item"
    assert_equal "Not GitHub? Pick another service", page.evaluate_script("document.activeElement.textContent").squish
  end

  test "a double click on another service picks it, and presses nothing that comes under the mouse" do
    Source.create!(name: "Stripe", kind: "stripe")
    sign_in_as users(:one)
    find(".beacon-waits").click
    # What comes under the mouse, wherever the service stood. Between the two presses, the page can take longer here than the
    # half second in which a person makes them.
    execute_script <<~JS
      const { setTimeout } = window
      window.setTimeout = (run, wait, ...rest) => setTimeout(run, wait === 500 ? 60_000 : wait, ...rest)
      sessionStorage.presses = 0
      addEventListener("turbo:submit-end", () => {
        const button = document.createElement("button")
        button.style.cssText = "position: fixed; inset: 0; z-index: 9; opacity: 0"
        button.onclick = () => sessionStorage.presses++
        document.documentElement.append(button)
      }, { once: true })
    JS
    x, y = evaluate_script("(({ x, y, width, height }) => [ x + width / 2, y + height / 2 ])(arguments[0].getBoundingClientRect())", find_button("Uptime check"))
    press = ->(count) { %w[ mousePressed mouseReleased ].each { |type| page.driver.browser.execute_cdp("Input.dispatchMouseEvent", type:, x:, y:, button: "left", clickCount: count) } }

    press.(1)
    assert_text "Listening for the first webhook from Uptime check"
    press.(2)
    assert_equal "0", evaluate_script("sessionStorage.presses")

    press.(1)
    assert_equal "1", evaluate_script("sessionStorage.presses"), "a press of its own counts at once"
  end

  test "without JavaScript, a person picks another service too" do
    Source.create!(name: "Stripe", kind: "stripe")
    emulate(scheme: "light", width: 320, touch: true, javascript: false)
    sign_in_as users(:one)

    choose_again "Not Stripe?", "GitHub"

    assert_text "Listening for the first webhook from GitHub"
  end

  test "a person whose service was checked under another name sees only the checks of the service that they picked" do
    source = Source.create!(name: "Dropbox", kind: "dropbox")
    source.check_url
    sign_in_as users(:one)
    assert_selector ".beacon .alert", text: "Dropbox checked this URL"

    choose_again "Not Dropbox?", "GitHub"

    assert_text "Listening for the first webhook from GitHub"
    assert_no_text "Dropbox checked this URL"
  end

  test "a person whose sender cannot reach postie pastes its command anywhere on the page, and has a first event" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)
    command = find(".code-block", text: "Or try it from a terminal").find("code").text

    paste "Deploy is done"
    assert_selector "#paste_text_error", text: "That is neither JSON nor a curl command."
    read_again
    assert_selector "#paste_text_error", text: "That is neither JSON nor a curl command."
    assert_field "Or paste a JSON body or a curl command", with: "Deploy is done", focused: true
    assert_empty Event.all

    paste command
    assert_selector "h1", text: "Where should it go?"
    assert_no_selector "#paste"
    assert_equal({ "hello" => "postie" }, Event.sole.payload)

    page.refresh
    assert_selector "h1", text: "Where should it go?"
  end

  test "a paste of nothing but spaces says what postie reads" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)

    paste " \n "

    assert_selector "#paste_text_error", text: "Paste a JSON body or a curl command first."
  end

  test "a second paste while the first is on its way makes no second event" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)

    2.times { paste JSON.generate(id: "evt_1", object: "event", type: "invoice.paid") }

    assert_selector "h1", text: "Where should it go?"
    assert_equal 1, Event.count
  end

  test "a paste goes to the source that the waiting wire shows, also after another one comes" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)
    paste "Deploy is done"
    assert_selector "#paste_text_error"

    newest = Source.create!(name: "Shop orders")
    read_again
    assert_selector ".code-block", text: hook_url(newest.token, host: page.server.host, port: page.server.port)
    assert_no_selector "#paste_text_error"

    find("h1", text: "Send a webhook here").click
    paste JSON.generate(id: "evt_1", object: "event", type: "invoice.paid")
    assert_selector "h1", text: "Where should it go?"
    assert_equal newest, Event.sole.source
  end

  test "a person on a touchscreen pastes a body into the field" do
    Source.create!(name: "Shop orders", kind: "stripe")
    emulate(scheme: "light", width: 390, touch: true)
    sign_in_as users(:one)

    fill_in "Or paste a JSON body or a curl command", with: JSON.generate(id: "evt_1", object: "event", type: "invoice.paid")
    click_on "Make it an event"

    assert_selector ".beacon", text: "invoice.paid from Shop orders is here", normalize_ws: true
  end

  test "the menu of samples stays open, with the keyboard in it, while the wire reads itself again" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)
    find("summary", text: "Send a sample").click
    page.execute_script "document.querySelector('details[open] .menu-item').focus()"

    2.times { read_again }

    assert_selector "details.menu[open]"
    assert_equal "A GitHub push", page.evaluate_script("document.activeElement.textContent").squish
  end

  test "the keyboard goes on to the next step when the wire moves on by itself" do
    source = Source.create!(name: "Shop orders", kind: "stripe")
    sign_in_as users(:one)
    find(".code-block button", match: :first).click

    source.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))

    assert_selector "h1", text: "Where should it go?", wait: 10
    assert_equal "Where should it go?", page.evaluate_script("document.activeElement.textContent").squish
  end

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"
    long = "Payments of all business customers #{"billing" * 10}"

    test "every step of the first run #{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)
      assert_selector "h1", text: "What should postie listen to?"
      assert_design "first run #{label}, what sends", lacking: [ "controls", "scroll regions" ]

      source = Source.create!(name: long, kind: "meta")
      source.check_url
      visit root_path
      assert_selector ".beacon .alert", text: "Meta checked this URL"
      assert_design "first run #{label}, first event", lacking: [ "scroll regions" ]
      places = places_of_scene
      find("summary", text: "Not Meta?").click
      assert_design "first run #{label}, another service", within: "details[open]", lacking: [ "scroll regions" ]

      event = receive_event(source, name: long)
      destination = Destination::Slack.create!(name: long, webhook_url: "http://127.0.0.1:9/a")
      visit root_path
      assert_step "Where should it go?", places
      assert_design "first run #{label}, where it goes", lacking: [ "scroll regions" ]

      visit new_connection_path(source_id: source.id, destination_id: destination.id)
      assert_selector ".editor-lead"
      assert_design "first run #{label}, its message", lacking: [ "scroll regions" ]

      connection = Connection.create!(source:, destination:, transform: sending("Hello"))
      visit new_connection_path
      assert_selector ".alert", text: "is already connected to"
      assert_design "first run #{label}, its message again", lacking: [ "scroll regions" ]

      visit root_path
      assert_step "Send the first message", places
      assert_design "first run #{label}, connected", lacking: [ "scroll regions" ]

      receive_event(source, { connection => :failed })
      visit root_path
      assert_step "did not take the message", places
      assert_design "first run #{label}, not taken", lacking: [ "scroll regions" ]

      event.update!(headers: { "user-agent" => "postie" })
      event.deliveries.create!(connection:, status: :delivered, delivered_at: Time.current).attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 200, response_body: "ok")
      visit root_path
      assert_step "has your first message", places
      assert_design "first run #{label}, done", lacking: [ "scroll regions" ]
    end
  end

  private
    def source_with_an_event
      Source.create!(name: "Stripe", kind: "stripe").tap { it.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json)) }
    end

    def fill_in_destination
      fill_in "Name", with: "billing"
      fill_in "Webhook URL", with: "#{@slack.url}/services/billing"
    end

    def create_destination
      fill_in_destination
      click_on "Create destination"
    end

    # The page can have the form again, though postie made what the first press asked for.
    def reload_before_the_answer_to(button)
      made = yield
      page.execute_script "arguments[0].click(); setTimeout(() => location.reload(), 5)", find_button(button)
      Timeout.timeout(10) { sleep 0.05 until yield > made }
      assert_selector "h1", text: /connection|destination/
    end

    def messages
      Array.new(@slack.messages.size) { @slack.messages.pop(true).fetch("text") }
    end

    # Where the stepper, the mark after it, the status and the title are on the page.
    def places_of_scene
      page.evaluate_script <<~JS
        (() => {
          const place = (part) => { const { left, top } = part.getBoundingClientRect(); return [ left, top + scrollY ] }
          const words = document.createRange()
          words.selectNode(document.createTreeWalker(document.querySelector(".progress ~ [role=status], .progress ~ * [role=status]"), NodeFilter.SHOW_TEXT).nextNode())
          return {
            steps: [ ...document.querySelectorAll(".progress-bead") ].map(place), mark: place(document.querySelector(".progress + *")),
            line: place(words)[1], title: place(document.querySelector("[data-live-target=landing]"))[1]
          }
        })()
      JS
    end

    def assert_step(title, places, notice: nil)
      assert_selector "[data-live-target=landing]", text: title, wait: 10
      assert_equal places, places_of_scene, title
      notice ? assert_text(notice) : assert_no_selector("[id^=flash-]")
    end

    # The names in the line under the mark that lose their end, by the width of the window. Each keeps 60 px, and all of
    # the words between are there.
    def names_cut_at(*widths)
      widths.index_with do |width|
        cdp "Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false
        cut, least, lost = page.evaluate_script <<~JS
          (() => {
            const line = document.querySelector("#first-news")
            const names = [ ...line.querySelectorAll("strong") ].filter((name) => name.scrollWidth > name.clientWidth)
            const { left, right } = line.getBoundingClientRect()
            const lost = [ ...line.childNodes ].filter((part) => {
              const words = document.createRange()
              words.selectNode(part)
              const box = (part.tagName ? part : words).getBoundingClientRect()
              return box.left < left - 1 || box.right > right + 1
            })
            return [ names.map((name) => name.textContent), Math.min(...names.map((name) => name.clientWidth), 60), lost.map((part) => part.textContent) ]
          })()
        JS
        assert_equal [ 60, [] ], [ least, lost ], "at #{width}px"
        cut
      end
    end

    # Counts the movements of the mark, and keeps the elements to tell them from others. A screen reader says what changes
    # in a status that was there before.
    def watch_mark
      page.execute_script <<~JS
        window.kept = [ ".beacon-mark", ".beacon [role=status]" ].map((selector) => [ selector, document.querySelector(selector) ])
        window.moves = 0
        window.kept[0][1].addEventListener("transitionrun", () => window.moves++)
      JS
    end

    def assert_mark_moved(title, motion)
      assert_selector "h1", text: title, wait: 10
      assert_empty page.evaluate_script("window.kept.filter(([ selector, element ]) => element !== document.querySelector(selector)).map(([ selector ]) => selector)"), "#{title}: another element"
      moves = page.evaluate_script("new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve(window.moves))))")
      motion == "reduce" ? assert_equal(0, moves, title) : assert_operator(moves, :>, 0, title)
      page.execute_script "window.moves = 0"
    end

    # As a person pastes with the keyboard or a menu, where the keyboard is.
    def paste(text)
      page.execute_script <<~JS, text
        const data = new DataTransfer()
        data.setData("text/plain", arguments[0])
        document.activeElement.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }))
      JS
    end

    def choose_again(question, service)
      find("summary", text: question).click
      click_on service
    end

    # Waits until the wire has read itself again, as it does a second after it loads and then each minute.
    def read_again
      page.execute_script <<~JS
        window.read = false
        addEventListener("turbo:load", () => { window.read = true }, { once: true })
        document.dispatchEvent(new Event("visibilitychange"))
      JS
      deadline = 10.seconds.from_now
      sleep 0.1 until page.evaluate_script("window.read") || Time.current > deadline
      assert page.evaluate_script("window.read"), "The wire did not read itself again."
    end

    # A delivery to Slack joins the line of the channel, and the job of the line sends it.
    def deliver
      2.times { perform_enqueued_jobs }
    end
end
