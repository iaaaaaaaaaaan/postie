require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/fake_slack"
require "test_helpers/live_page_test_helper"

class FirstRunSystemTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit, LivePageTestHelper

  setup do
    [ Event, Connection, Destination, Source ].each(&:delete_all)
    @slack = FakeSlack.new
  end

  teardown { @slack.stop }

  { 1280 => 900, 360 => 800 }.each do |width, height|
    test "the scene of a first run holds its place from the first webhook to the first message, also through one that did not arrive, at #{width}px" do
      cdp "Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: width < 500
      sign_in_as users(:one)
      click_on "GitHub"
      assert_selector "h1", text: "Send a webhook here"
      places = places_of_scene

      Source.sole.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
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
      assert_selector ".beacon", text: "Slack answered 404 Not Found"

      click_on "Edit billing"
      fill_in "Webhook URL", with: "#{@slack.url}/services/billing"
      click_on "Save"
      assert_step "billing did not take the message", places
      assert_text "billing changed since then. Send it again."

      click_on "Send it again"
      assert_step "The first message is on its way", places
      deliver
      assert_step "billing has your first message", places
    end
  end

  test "the next step of a first run shows from its top to a person who was further down in the step before" do
    source = Source.create!(name: "Shop orders", kind: "github")
    cdp "Emulation.setDeviceMetricsOverride", width: 390, height: 664, deviceScaleFactor: 1, mobile: true
    sign_in_as users(:one)
    within(".code-block", text: "Or try it from a terminal") { click_on "Copy" }
    assert_operator page.evaluate_script("scrollY"), :>, 0

    source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_selector "h1", text: "Where should it go?"
    assert_equal 0, page.evaluate_script("scrollY")
  end

  test "a person who reads what went wrong with a first message, or types in the search below, stays there while webhooks come in" do
    source = Source.create!(name: "GitHub", kind: "github")
    connection = connect(source)
    receive_event(source, { connection => :failed })
    window = ->(height) { cdp "Emulation.setDeviceMetricsOverride", width: 1280, height:, deviceScaleFactor: 1, mobile: false }
    window.(480)
    sign_in_as users(:one)
    assert_selector "h1", text: "deploys did not take the message"
    page.execute_script "scrollTo(0, 150)"

    delivery = receive_event(source, { connection => :queued }).deliveries.sole
    assert_selector "h1", text: "The first message is on its way", wait: 10
    assert_equal 150, page.evaluate_script("scrollY")

    window.(640) # so that it shows the end of the scene and the search
    page.execute_script "document.querySelector('#wire-find').scrollIntoView({ block: 'end' }); document.querySelector('#wire-find').focus()"
    place = page.evaluate_script("scrollY")
    delivery.update!(status: :delivered, delivered_at: Time.current)
    assert_selector "h1", text: "deploys has your first message", wait: 10
    assert_equal place, page.evaluate_script("scrollY")
  end

  test "a person who reads the wire below a first run stays there when its next step comes" do
    source = Source.create!(name: "GitHub", kind: "github")
    30.times { receive_event(source) }
    cdp "Emulation.setDeviceMetricsOverride", width: 1280, height: 640, deviceScaleFactor: 1, mobile: false
    sign_in_as users(:one)
    assert_selector "h1", text: "Where should it go?"
    page.execute_script "document.querySelector('.line:nth-child(15)').scrollIntoView()"

    connect(source)

    assert_selector "h1", text: "Send the first message"
    assert_operator page.evaluate_script("scrollY"), :>, 0
  end

  test "a person who picked the wrong service picks another at the same URL, which Back and a reload keep, and the keyboard goes on from there" do
    sign_in_as users(:one)
    click_on "Amazon SNS"
    assert_selector "h1", text: "Send a webhook here"
    url = find(".code-block", text: "/hooks/", match: :first).find("code").text

    find("summary", text: "Not Amazon SNS?").send_keys :enter, :tab
    page.active_element.send_keys :enter
    assert_text "Listening for the first webhook from GitHub"
    assert_no_selector ".menu-item"
    assert_equal "Not GitHub? Pick another service", page.evaluate_script("document.activeElement.textContent").squish
    assert_no_selector "#flash-notice"
    assert_text "In a repository on GitHub, open Settings, then Webhooks"

    page.refresh
    assert_text "Listening for the first webhook from GitHub"
    click_on "Name, signature check and more"
    assert_selector "h1", text: "GitHub"
    page.go_back
    assert_text "Listening for the first webhook from GitHub"

    choose_again "Not GitHub?", "Something else"
    assert_selector "[role=status]", exact_text: "Listening for the first webhook"
    choose_again "Pick the service", "Amazon SNS"
    assert_text "In Amazon SNS, add a subscription to the topic"
    assert_equal url, find(".code-block", text: "/hooks/", match: :first).find("code").text
    assert_equal "Amazon SNS", Source.sole.name
  end

  test "a double click on another service picks it, and presses nothing that comes under the mouse" do
    Source.create!(name: "GitHub", kind: "github")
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
    x, y = evaluate_script("(({ x, y, width, height }) => [ x + width / 2, y + height / 2 ])(arguments[0].getBoundingClientRect())", find_button("Amazon SNS"))
    press = ->(count) { %w[ mousePressed mouseReleased ].each { |type| page.driver.browser.execute_cdp("Input.dispatchMouseEvent", type:, x:, y:, button: "left", clickCount: count) } }

    press.(1)
    assert_text "Listening for the first webhook from Amazon SNS"
    press.(2)
    assert_equal "0", evaluate_script("sessionStorage.presses")

    press.(1)
    assert_equal "1", evaluate_script("sessionStorage.presses"), "a press of its own counts at once"
  end

  test "a person whose sender cannot reach postie pastes a body anywhere on the page, and has a first event" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)
    paste "Deploy is done"
    assert_selector "#paste_text_error", text: "That is not JSON."
    refresh_page
    assert_selector "#paste_text_error", text: "That is not JSON."
    assert_field "Or paste JSON", with: "Deploy is done", focused: true
    assert_empty Event.all

    paste %({"hello":"postie"})
    assert_selector "h1", text: "Where should it go?"
    assert_no_selector "#paste"
    assert_equal({ "hello" => "postie" }, Event.sole.payload)

    page.refresh
    assert_selector "h1", text: "Where should it go?"
  end

  test "a second paste while the first is on its way makes no second event" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)

    2.times { paste JSON.generate(type: "deploy.finished") }

    assert_selector "h1", text: "Where should it go?"
    assert_equal 1, Event.count
  end

  test "a paste goes to the source that the waiting wire shows, also after another one comes" do
    Source.create!(name: Source::FIRST_NAME)
    sign_in_as users(:one)
    fill_in "Or paste JSON", with: "Deploy is done"
    click_on "Make it an event"
    assert_selector "#paste_text_error"

    newest = Source.create!(name: "Shop orders")
    refresh_page
    assert_selector ".code-block", text: hook_url(newest.token, host: page.server.host, port: page.server.port)
    assert_no_selector "#paste_text_error"

    find("h1", text: "Send a webhook here").click
    paste JSON.generate(type: "deploy.finished")
    assert_selector "h1", text: "Where should it go?"
    assert_equal newest, Event.sole.source
  end

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"
    long = "Payments of all business customers #{"billing" * 10}"

    test "every step of the first run #{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      assert_selector "h1", text: "What should postie listen to?"
      assert_design "first run #{label}, what sends"

      source = Source.create!(name: long, kind: "sns")
      source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: "{}"))
      visit root_path
      assert_selector ".beacon .alert", text: "Amazon SNS checked this URL"
      assert_design "first run #{label}, first event"
      assert_equal 0, evaluate_script("document.getAnimations().filter(({ effect }) => effect.getTiming().duration > 0).length"), "the window asks for less motion"
      places = places_of_scene
      find("summary", text: "Not Amazon SNS?").click
      assert_design "first run #{label}, another service", within: "details[open]"

      event = receive_event(source, name: long)
      destination = Destination::Slack.create!(name: long, webhook_url: "http://127.0.0.1:9/a")
      visit root_path
      assert_step "Where should it go?", places
      assert_design "first run #{label}, where it goes"

      visit new_connection_path(source_id: source.id, destination_id: destination.id)
      assert_selector ".editor-lead"
      assert_design "first run #{label}, its message"

      connection = Connection.create!(source:, destination:, transform: sending("Hello"))
      visit new_connection_path
      assert_selector ".alert", text: "is already connected to"
      assert_design "first run #{label}, its message again"

      visit root_path
      assert_step "Send the first message", places
      assert_design "first run #{label}, connected"

      receive_event(source, { connection => :failed })
      visit root_path
      assert_step "did not take the message", places
      assert_design "first run #{label}, not taken"

      event.update!(headers: { "user-agent" => "postie" })
      event.deliveries.create!(connection:, status: :delivered, delivered_at: Time.current).attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 200, response_body: "ok")
      visit root_path
      assert_step "has your first message", places
      assert_design "first run #{label}, done"
    end
  end

  private
    # Where the stepper, the mark after it, the status and the title are on the page.
    def places_of_scene
      page.evaluate_script <<~JS
        (() => {
          const place = (part) => { const { left, top } = part.getBoundingClientRect(); return [ left, top + scrollY ] }
          const words = document.createRange()
          words.selectNode(document.createTreeWalker(document.querySelector(".progress ~ [role=status], .progress ~ * [role=status]"), NodeFilter.SHOW_TEXT).nextNode())
          return {
            steps: [ ...document.querySelectorAll(".progress-bead") ].map(place), mark: place(document.querySelector(".progress + *")),
            line: place(words)[1], title: place(document.querySelector(".beacon h1"))[1]
          }
        })()
      JS
    end

    def assert_step(title, places)
      assert_selector ".beacon h1", text: title, wait: 10
      assert_equal places, places_of_scene, title
      assert_no_selector "[id^=flash-]"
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

    # A delivery to Slack joins the line of the channel, and the job of the line sends it.
    def deliver
      2.times { perform_enqueued_jobs }
    end
end
