require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/editor_test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/live_page_test_helper"
require "test_helpers/queue_test_helper"

class ConnectionsTest < ApplicationSystemTestCase
  include DesignAudit
  include EditorTestHelper
  include SlackTestHelper
  include EndpointTestHelper
  include LivePageTestHelper
  include QueueTestHelper

  LONG_NAME = "billing" * 20
  EVENTS = JSON.parse(Rails.root.join("test/fixtures/files/github_events.json").read)

  BROKEN_VALUES = <<~JS
    [ ...document.querySelectorAll(".output-headers dd") ].filter((value) => {
      const lines = [ ...value.getClientRects() ]
      return lines.length > 1 && !value.textContent.includes(" ") && lines.reduce((sum, line) => sum + line.width, 0) < value.parentElement.clientWidth
    }).map((value) => value.textContent)
  JS

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the connection screens #{label} meet the design criteria" do
      record_events
      sources(:shop).update!(name: LONG_NAME)
      destinations(:deploys).update!(name: LONG_NAME)
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit connections_path
      assert_selector "h1", text: "Connect a source to a destination"
      assert_design "connections #{label}, empty"

      click_on "New connection"
      assert_events
      assert_design "new connection #{label}, Input"
      show_pane "Transform", width
      assert_design "new connection #{label}"
      show_pane "Output", width
      assert_design "new connection #{label}, Output"
      show_pane "Transform", width

      click_on "Add a step here", match: :first
      assert_design "new connection #{label}, step menu", within: ".editor-popover:popover-open"
      click_on "Route"
      click_on "+ Case"
      assert_selector ".menu-item", exact_text: "event.kind is push"
      assert_design "new connection #{label}, case menu", within: ".editor-popover:popover-open"
      find(".menu-item", exact_text: "event.kind is push").click
      assert_field placeholder: "Case 1", with: "push"
      send_keys :escape
      find(".flow-pill", text: "mina", match: :first).click
      assert_selector ".menu-item", text: "UPPER CASE"
      assert_design "new connection #{label}, format menu", within: ".editor-popover:popover-open"
      scroll_to find(".flow-pill", text: "mina", match: :first), align: :center # The audit by touch and by mouse moved it.
      find(".menu-item", text: "UPPER CASE").click
      assert_selector ".editor-menu-applied", count: 2
      assert_design "new connection #{label}, format applied", within: ".editor-popover:popover-open"
      send_keys :escape
      find("label", exact_text: "Fields").click
      assert_design "new connection #{label}, pills show fields"
      click_on "Add a field to the message", match: :first
      fill_in "Search fields", with: "nothing"
      assert_text "No field has these words."
      assert_design "new connection #{label}, no field matches", within: ".editor-popover:popover-open"
      send_keys :escape

      show_pane "Input", width
      select LONG_NAME, from: "Source"
      assert_text "No events yet"
      assert_design "new connection #{label}, a source without events"

      connect_github JSON.parse(file_fixture("flows/t4.json").read)
      visit connections_path
      find(".list a", text: "github").click
      assert_selector "h1", text: "github to #{LONG_NAME}"
      assert_selector ".flow-each"
      assert_design "edit connection #{label}, with For each"
      scroll_to find(".flow-each"), align: :center
      find(".flow-each .flow-pill", match: :first).click
      assert_selector ".editor-menu-applied", count: 2
      assert_design "edit connection #{label}, a field with a link", within: ".editor-popover:popover-open"
      send_keys :escape

      if width < 768
        find(".page-header summary").click
        assert_design "edit connection #{label}, the menu of its actions", within: ".page-header details[open]"
        send_keys :escape
      end
      press_in_head "Delete", width
      assert_selector "dialog"
      assert_design "edit connection #{label}, Delete dialog open", within: "dialog[open]"
    end

    test "connections that hold their deliveries #{label} meet the design criteria" do
      record_events
      paused = connect_github(sending("push"))
      paused.source.update!(name: LONG_NAME)
      down = forward(url: "https://api.example.com/hooks")
      down.update!(name: LONG_NAME, health: "down", failing_since: 2.days.ago, last_answer: "The endpoint did not answer in time.")
      Connection.create!(source: paused.source, destination: down, transform: Transform.starter("http"))
      paused.pause
      paused.source.events.create!(headers: {}, body: "{}")
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit connections_path
      assert_text "1 delivery waits here"
      assert_text "Trying the oldest every 5 minutes."
      assert_design "connections #{label}, with held deliveries"

      visit edit_connection_path(paused)
      assert_button "Resume and send 1", count: 1
      if width < 768
        find(".page-header summary").click
        assert_design "edit connection #{label}, menu", within: ".page-header details[open]"
        send_keys :escape
      end
    end

    test "a request to an endpoint #{label} meets the design criteria" do
      record_events
      destination = forward(url: start_endpoint { [ 422, {}, [ "unknown field " * 40 ] ] }.url, sign_in: "bearer", token: "secret")
      Connection.create!(source: sources(:github), destination:, transform: posting(LONG_NAME, " ", { path: "body" }))
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit connections_path
      find(".list a", text: "github").click
      assert_selector ".flow-send", text: LONG_NAME
      assert_design "endpoint #{label}"
      show_pane "Output", width
      assert_selector "dt", text: "webhook-signature:"
      press_in_head "Send test", width
      assert_selector "#test-result", text: "The test was refused"
      assert_design "endpoint #{label}, Output"
      assert_empty evaluate_script(BROKEN_VALUES), "header values that break although they fit on a line"
    end
  end

  test "the design criteria find lines that come near each other, boxes off the grid and a state between two steps" do
    record_events
    connection = connect_github(sending({ path: "body.sender.login" }))
    sign_in_as users(:one)
    emulate(scheme: "light", width: 1280, touch: false)
    visit edit_connection_path(connection)
    assert_selector ".flow-text .flow-pill"
    assert_empty design_failures

    {
      ".flow-between { padding-block: 0 }" => /flow-node.* 0px from one of .*flow-add/,
      ".flow-send { border: 0 }" => /badge.* "Sends this event" is a state between the steps/,
      ".page-header > .actions { gap: 4px }" => /button.* 4px from one of .*button/,
      ".editor-pane-header { min-block-size: 0; padding-block: 4px }" => /editor-pane-header.* 5px from one of .*tabs/,
      ".flow-node { padding-inline: 8px }" => /flow-node.* has a padding of 8px beside its border at the right and left, use --inset-8/,
      ".flow-text { min-block-size: 130px !important }" => /flow-text.* is 130px high, not a multiple of 4px/
    }.each do |defect, words|
      assert_not_empty design_failures(defect).grep(words), defect
    end
  end

  test "a user shapes the request of an endpoint, tests it, and saves it" do
    record_events
    endpoint = start_endpoint
    destination = forward(url: "#{endpoint.url}/hooks", sign_in: "bearer", token: "a-secret")
    push = sources(:github).events.newest_first.find_by!(topic: "push")
    sign_in_as users(:one)

    visit new_connection_path
    select "github", from: "Source"
    select "billing", from: "Destination"
    assert_selector ".output-request-line", text: "POST #{endpoint.url}/hooks"
    assert_selector "dd", text: "Bearer ••••••••"
    assert_no_text "a-secret"

    find(".editor-events summary", exact_text: "push").click
    click_on "Add a step here", match: :first
    click_on "Only continue if"
    click_on "+ Rule"
    fill_in "Search fields", with: "x-github-event"
    send_keys :enter
    assert_marks "push" => "Sends", "issues · opened" => "Skips"
    find("[aria-label='Message text']").send_keys :home, '{"event":'
    broken = "This looks like JSON, but it is not, so it goes out as plain text. Check its quotes, commas and brackets."
    assert_text broken
    assert_selector "dd", text: "text/plain; charset=utf-8"
    find("[aria-label='Message text']").send_keys :end, "}"
    assert_selector ".output-body", text: /\A\{\s+"event": \{\s+"ref"/
    assert_no_text broken
    shown = find(".output-body").text
    assert_text "The body is laid out here for reading. The signature is of the body as postie sends it."

    assert_no_difference -> { Connection.count + Delivery.count } do
      click_on "Send test"
      assert_text "The endpoint answered 200 OK."
    end
    request = endpoint.requests.pop(true)
    assert_equal [ "/hooks", { "event" => push.payload }, "Bearer a-secret" ], [ request.path, JSON.parse(request.body), request.headers["authorization"] ]
    assert_equal JSON.parse(shown), JSON.parse(request.body)
    assert signed?(request, destination.signing_secret)

    click_on "Create connection"
    assert_text "github is connected to billing"
    go_back
    assert_no_button "Create connection" # which would make another one
    perform_enqueued_jobs { post_hook push }
    assert_equal JSON.parse(shown), JSON.parse(endpoint.requests.pop(true).body)

    visit connections_path
    click_on "github to billing"
    assert_marks "push" => "Sends", "issues · opened" => "Skips"

    find(".flow-rule [aria-label=Value]").set("nothing")
    assert_marks "push" => "Skips"
    click_on "Save"
    assert_selector "dialog", text: "Now push and push · tag go to billing."
    click_on "Save anyway"
    assert_text "Updated github to billing."
  end

  test "a user pauses a connection on its page, and resumes it in the list" do
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    connection = connect_github(sending("Hello"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    button = find_button("Pause").rect
    click = -> { page.driver.browser.action.move_to_location((button.x + button.width / 2).round, (button.y + button.height / 2).round).click.perform }
    click.call
    assert_text "New events wait here until you resume, each for up to 30 days."
    assert_selector "button[aria-label='Resume, github to deploys']:focus"
    click.call
    sleep 0.3
    assert connection.reload.paused?, "a second press at the same place resumes it"
    2.times { sources(:github).events.create!(headers: {}, body: "{}") }
    perform_enqueued_jobs
    assert_empty slack.messages

    visit connections_path
    assert_selector ".badge", text: "Paused · 2 held"
    click_on "Resume and send 2"
    assert_text "2 waiting, sending up to 1 a second."
    assert_no_button "Resume"
    assert_selector "a:focus", text: "github to deploys"
    run_jobs_as_time_goes_by
    assert_equal [ "Hello", "Hello" ], texts_sent_to(slack)
  end

  test "Resume takes the focus of Pause, and shows it to a person with a keyboard only" do
    connection = connect_github(sending("Hello"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    # Safari does this itself.
    execute_script <<~JS
      new MutationObserver(() => document.querySelector("[autofocus]")?.focus({ focusVisible: true })).observe(document.body, { childList: true, subtree: true })
    JS

    click_on "Pause"
    assert_selector "button[aria-label='Resume, github to deploys']:focus"
    assert_no_selector "button:focus-visible"

    find_button("Resume").send_keys :enter
    assert_selector "button[aria-label='Pause github to deploys']:focus-visible"

    # On a phone, Pause is in a menu that is closed again.
    emulate(scheme: "light", width: 390, touch: true)
    press_in_head "Pause", 390
    assert_selector "button[aria-label='Resume, github to deploys']:focus"
    find_button("Resume").send_keys :enter
    assert_selector "summary:focus", text: "More for github to deploys"
    assert_no_button "Resume"
  end

  test "a list that a person left right after Resume takes no focus after a link, so it opens at its top" do
    connect_github(sending("Hello")).pause
    sign_in_as users(:one)
    visit connections_path
    click_on "Resume"
    assert_no_button "Resume"
    click_on "Sources"
    assert_selector "h1", text: "Sources"
    execute_script <<~JS
      window.focused = []
      addEventListener("focusin", ({ target }) => { if (target.closest("main")) window.focused.push(target.textContent.trim()) })
    JS

    click_on "Connections"
    assert_selector "h1", text: "Connections"

    assert_empty evaluate_script("window.focused")
  end

  { 1440 => false, 320 => true }.each do |width, touch|
    test "a second click at the same place never changes another connection, #{width} px wide" do
      connect_github(sending("Hello"))
      %w[ alerts billing ].each { |name| Connection.create!(source: sources(:github), destination: Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello")) }
      2.times { sources(:github).events.create!(headers: {}, body: "{}") }
      emulate(scheme: "light", width:, touch:)
      Connection.find_each(&:pause)
      sign_in_as users(:one)

      visit connections_path
      button = find("button[aria-label='Resume and send 2, github to billing']").rect
      click = -> { page.driver.browser.action.move_to_location((button.x + button.width / 2).round, (button.y + button.height / 2).round).click.perform }
      rows = all(".list-item").map { it.rect.y }
      click.call
      assert_selector "a:focus", text: "github to billing"
      assert_equal rows, all(".list-item").map { it.rect.y }, "a click moves no row"
      click.call

      sleep 0.3
      assert_equal %w[ alerts deploys ], Connection.paused.map { it.destination.name }.sort
      assert_current_path connections_path
      assert_no_selector ".alert"

      find("button[aria-label='Resume and send 2, github to deploys']").click
      assert_selector "a:focus", text: "github to deploys"
      refresh_page
      assert_equal rows, all(".list-item").map { it.rect.y }, "a row that was left moves the ones below it"
    end
  end

  test "a pause in the editor keeps what the user did not save" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("[aria-label='Message text']").send_keys(" not yet")
    assert_selector ".output-message-body", text: "Saved not yet"
    click_on "Pause"
    assert_selector "button[aria-label='Resume, github to deploys']:focus"
    assert_text "New events wait here until you resume, each for up to 30 days."
    assert connection.reload.paused?
    assert_selector ".output-message-body", text: "Saved not yet"

    # An error page, such as that of a server that restarts, leaves the head as it is.
    execute_script "Object.assign(arguments[0].form, { method: 'get', action: '/500.html' }); arguments[0].click()", find_button("Resume")
    assert_text "postie does not answer."
    assert_button "Save", wait: 0
    assert_no_text "postie does not answer." # once it answered again

    click_on "Save"
    assert_text "Updated github to deploys."
    assert_equal [ sending("Saved not yet"), true ], connection.reload.then { [ it.transform, it.paused? ] }
  end

  { "first" => { pause: 0.5, save: 3 }, "last" => { pause: 5, save: 0 } }.each do |place, seconds|
    test "a save goes on when a pause that the user pressed just before it is answered #{place}, and so does the page that it leads to" do
      connection = connect_github(sending("Saved"))
      sign_in_as users(:one)
      visit edit_connection_path(connection)
      slow = { "Connections::PausesController#create" => seconds[:pause], "ConnectionsController#update" => seconds[:save] }

      as_starts "process_action.action_controller", ->(payload) { sleep slow.fetch(payload.values_at(:controller, :action).join("#"), 0) } do
        click_on "Pause"
        click_on "Save"
        assert_text "Updated github to deploys.", wait: CATCH_UP
        refresh_page
        assert_equal place == "first", connection.reload.paused?, "the next page does not wait for the pause"
      end
    end
  end

  test "the list follows what others and destinations do, after a click in it too, and keeps the focus" do
    github = connect_github(sending("Hello"))
    shop = Connection.create!(source: sources(:shop), destination: github.destination, transform: sending("Hello"))
    [ github, shop ].each(&:pause)
    sign_in_as users(:one)
    click_on "Connections"
    row = find("#row_connection_#{github.id}")
    place = row.rect.y

    find("button[aria-label='Resume, github to deploys']").click
    assert_selector ".shell-place", text: "1 of 2 paused", wait: CATCH_UP
    find("h1").hover
    github.reload.pause
    assert_selector ".badge", text: "Paused", count: 2, wait: CATCH_UP
    assert_selector "a:focus", text: "github to deploys"
    assert_equal place, row.rect.y

    github.reload.resume
    go_down github
    assert_selector "#row_connection_#{github.id}", text: /Retrying · 3 held.*deploys down since/m, wait: CATCH_UP
    assert_text "shop to deploys"
    shop.destroy!
    assert_no_text "shop to deploys", wait: CATCH_UP
  end

  test "a notice stays when its page refreshes" do
    connection = connect_github(sending("Hello"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    click_on "Save"
    assert_text "Updated github to deploys."

    refresh_page

    assert_text "Updated github to deploys."
    click_on "Destinations"
    assert_no_text "Updated github to deploys."
  end

  test "the rules of a flow fit the Transform pane at every width" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    [ 390, 800, 900, 1024, 1280, 1440 ].each do |width|
      emulate(scheme: "light", width:, touch: false)
      assert_equal 0, evaluate_script("(flow => flow.scrollWidth - flow.clientWidth)(document.querySelector('.editor-flow .flow'))"), "the Transform pane scrolls sideways at #{width}px"
      name, delete = all(".flow-case", minimum: 2)[1].then { |step| [ step.find(".flow-case-name"), step.find("[aria-label='Delete this case']") ].map { it.rect.y + it.rect.height / 2 } }
      assert_in_delta name, delete, 1, "the button that deletes a step is not on the line of its name at #{width}px"
    end
  end

  test "a phone on its side does not zoom in on a text of the editor" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    emulate(scheme: "light", width: 844, touch: true)
    cdp "Emulation.setDeviceMetricsOverride", width: 844, height: 390, deviceScaleFactor: 1, mobile: true
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    within(".flow-case", match: :first) { click_on "+ Rule" }
    assert_field "Search fields"
    texts = ".flow :is(input:not([type=hidden]), select, [contenteditable=true]), .editor-popover input"
    assert_equal [ "16px" ], evaluate_script("[ ...new Set([ ...document.querySelectorAll(arguments[0]) ].map((text) => getComputedStyle(text).fontSize)) ]", texts)
  end

  test "a user changes the source of a connection, and deletes it" do
    connect_github sending("Paid")
    sign_in_as users(:one)

    click_on "Connections"
    assert_selector "h1", text: "Connections" # The wire has a link of the same name.
    click_on "github to deploys"
    select "shop", from: "Source"
    click_on "Save"
    assert_text "Updated shop to deploys."
    assert_equal sending("Paid"), Connection.sole.transform

    click_on "Connections"
    assert_selector "h1", text: "Connections" # The wire has a link of the same name.
    click_on "shop to deploys"
    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete connection"
    assert_text "Deleted shop to deploys."
    assert_no_link "shop to deploys"
  end

  private
    def record_events
      Event.delete_all
      EVENTS.each do |event|
        webhook, kind = Webhook.new(headers: event["headers"], body: event["body"].to_json), Source::Kind.find("github")
        sources(:github).events.create!(headers: webhook.headers, body: webhook.body, topic: kind.topic(webhook), **kind.tells(webhook), created_at: event["event"]["received_at"])
      end
    end

    # The events are here, and one of them is selected.
    def assert_events(**)
      assert_selector ".editor-event[aria-current=true]", visible: :all, **
    end

    # What the flow does with these kinds of event, as Input marks them.
    def assert_marks(marks)
      marks.each { |topic, does| assert_selector ".editor-events summary:has([aria-label=#{does}]):not(:has([aria-label]:not([aria-label=#{does}])))", exact_text: topic }
    end

    def design_failures(css = "")
      execute_script "const sheet = new CSSStyleSheet(); sheet.replaceSync(arguments[0]); document.adoptedStyleSheets = [ sheet ]", css
      rendered_audit["failures"]
    end

    def connect_github(transform)
      Connection.create!(source: sources(:github), destination: destinations(:deploys), transform:)
    end

    # Its destination answers "try again" to as many events as it takes.
    def go_down(connection)
      exchange = Destination::Exchange.new(request_line: "POST /", request_headers: {}, request_body: "{}", response_code: 503, response_body: "busy", error: nil)

      Destination::STREAK.times do
        delivery = connection.source.events.create!(headers: {}, body: "{}").deliveries.find_by!(connection:)
        connection.destination.hear(delivery, Destination::Retry.new(exchange:, wait: nil), Time.current)
      end
    end

    def post_hook(event)
      Net::HTTP.post(URI("#{Capybara.current_session.server.base_url}/hooks/#{sources(:github).token}"), event.body, event.headers.merge("content-type" => "application/json"))
    end
end
