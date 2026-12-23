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
    assert_selector ".guide", text: "An event is here: invoice.paid from Stripe.", wait: 10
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

    assert_selector ".guide", text: "Stripe is connected to billing"
    page.execute_script "window.firstDocument = true"
    click_on "Send it now"
    assert_selector ".guide", text: "The first message is on its way"
    deliver
    assert_selector ".guide", text: "billing has your first message", wait: 10
    assert_text "Slack answered 200 OK."
    assert page.evaluate_script("window.firstDocument")

    tested, sent = Array.new(2) { @slack.messages.pop(true) }
    assert_equal tested, sent

    page.refresh
    assert_selector ".guide", text: "billing has your first message"
  end

  test "a person who goes Back and sends each form again has one of each, and Slack gets each message once" do
    source = source_with_an_event
    sign_in_as users(:one)
    click_on "Slack"

    2.times do |time|
      create_destination
      assert_text "Created billing."
      assert_equal [ "billing" ], find_field("Destination").all("option").map(&:text)
      time.zero? ? page.go_back : click_on("Create connection")
    end

    assert_selector ".guide", text: "Stripe is connected to billing"
    page.go_back
    assert_selector ".alert", text: "Stripe is already connected to billing."
    click_on "Create connection"
    assert_selector ".guide", text: "Stripe is connected to billing"

    source.receive(Webhook.new(body: { id: "evt_2", object: "event", type: "invoice.payment_failed" }.to_json))
    deliver
    assert_equal [ "Stripe invoice.payment_failed · evt_2" ], messages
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
    click_on "Create connection"
    assert_selector ".guide", text: "Stripe is connected to billing"

    source.receive(Webhook.new(body: { id: "evt_2", object: "event", type: "invoice.payment_failed" }.to_json))
    deliver
    assert_equal [ "Stripe invoice.payment_failed · evt_2" ], messages
  end

  test "the wire says by itself that a connection is about to go, that it stays, and that it went" do
    source = Source.create!(name: "Shop orders")
    receive_event(source)
    connection = connect(source, "Team chat")
    sign_in_as users(:one)
    assert_selector ".guide", text: "Shop orders is connected to Team chat"
    page.execute_script "window.firstDocument = true"

    connection.delete_later
    assert_selector ".guide-title", text: "Where should it go?", wait: 10
    assert_no_text "from now on"

    Change::Undo.new(Change.last, by: users(:two)).run
    assert_selector ".guide", text: "Shop orders is connected to Team chat", wait: 10

    connection.delete_later
    assert_selector ".guide-title", text: "Where should it go?", wait: 10
    Change.last.update_columns(deletes_at: 1.second.ago)
    Change.last.finish_deletion
    assert_selector ".guide-title", text: "Where should it go?"
    assert_selector ".guide a", text: "Team chat", wait: 10

    source.delete_later
    assert_no_selector ".guide", wait: 10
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
    assert_selector ".guide", text: "An event is here: Version 2 from Releases."

    click_on "Slack"
    fill_in "Webhook URL", with: "#{@slack.url}/services/releases"
    click_on "Create destination"
    assert_select "Source", selected: "Releases"
    click_on "Create connection"
    click_on "Send it now"
    assert_selector ".guide", text: "The first message is on its way"
    deliver
    assert_selector ".guide", text: "Slack has your first message", wait: 10
    assert_no_text "This event was a sample."
  end

  test "a first message that does not arrive leads to what to change, and a sample then gets through" do
    source = Source.create!(name: "GitHub", kind: "github")
    destination = Destination::Slack.create!(name: "deploys", webhook_url: "#{@slack.url}/status/404")
    Connection.create!(source:, destination:, transform: sending("Hello"))
    sign_in_as users(:one)
    click_on "Send a sample"
    assert_selector ".guide", text: "The first message is on its way"
    deliver

    assert_selector ".guide", text: "deploys did not take the message", wait: 10
    assert_selector ".guide", text: "Slack answered 404 Not Found."
    click_on "Edit deploys"
    assert_selector "h1", text: "Edit destination"
    fill_in "Webhook URL", with: "#{@slack.url}/services/deploys"
    click_on "Save"

    assert_text "Updated deploys."
    click_on "Send a sample"
    assert_selector ".guide", text: "The first message is on its way"
    deliver
    assert_selector ".guide", text: "deploys has your first message", wait: 10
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
    # What comes under the mouse, wherever the service stood.
    execute_script <<~JS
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
    assert_selector ".guide-title", text: "Where should it go?"
    assert_no_selector "#paste"
    assert_equal({ "hello" => "postie" }, Event.sole.payload)

    page.refresh
    assert_selector ".guide-title", text: "Where should it go?"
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

    assert_selector ".guide-title", text: "Where should it go?"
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
    assert_selector ".guide-title", text: "Where should it go?"
    assert_equal newest, Event.sole.source
  end

  test "a person on a touchscreen pastes a body into the field" do
    Source.create!(name: "Shop orders", kind: "stripe")
    emulate(scheme: "light", width: 390, touch: true)
    sign_in_as users(:one)

    fill_in "Or paste a JSON body or a curl command", with: JSON.generate(id: "evt_1", object: "event", type: "invoice.paid")
    click_on "Make it an event"

    assert_selector ".guide", text: "An event is here: invoice.paid from Shop orders."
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

    assert_selector ".guide-title", text: "Where should it go?", wait: 10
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
      find("summary", text: "Not Meta?").click
      assert_design "first run #{label}, another service", within: "details[open]", lacking: [ "scroll regions" ]

      event = receive_event(source, name: long)
      destination = Destination::Slack.create!(name: long, webhook_url: "http://127.0.0.1:9/a")
      visit root_path
      assert_selector ".guide-title", text: "Where should it go?"
      assert_design "first run #{label}, where it goes", lacking: [ "scroll regions" ]

      visit new_connection_path(source_id: source.id, destination_id: destination.id)
      assert_selector ".editor-lead"
      assert_design "first run #{label}, its message", lacking: [ "scroll regions" ]

      connection = Connection.create!(source:, destination:, transform: sending("Hello"))
      visit new_connection_path(source_id: source.id, destination_id: destination.id)
      assert_selector ".alert", text: "is already connected to"
      assert_design "first run #{label}, its message again", lacking: [ "scroll regions" ]

      visit root_path
      assert_button "Send it now"
      assert_design "first run #{label}, connected", lacking: [ "scroll regions" ]

      receive_event(source, { connection => :failed })
      visit root_path
      assert_selector ".guide-title", text: "did not take the message"
      assert_design "first run #{label}, not taken", lacking: [ "scroll regions" ]

      event.update!(headers: { "user-agent" => "postie" })
      event.deliveries.create!(connection:, status: :delivered, delivered_at: Time.current)
      visit root_path
      assert_selector ".guide-title", text: "has your first message"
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

    # The page has the form again, though postie made what the first press asked for.
    def reload_before_the_answer_to(button)
      made = yield
      page.execute_script "arguments[0].click(); setTimeout(() => location.reload(), 5)", find_button(button)
      Timeout.timeout(10) { sleep 0.05 until yield > made }
      assert_button button
    end

    def messages
      Array.new(@slack.messages.size) { @slack.messages.pop(true).fetch("text") }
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
