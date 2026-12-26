require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/editor_test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/live_page_test_helper"

class ConnectionsTest < ApplicationSystemTestCase
  include DesignAudit
  include EditorTestHelper
  include SlackTestHelper
  include EndpointTestHelper
  include LivePageTestHelper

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
      select "github", from: "Source"
      assert_events
      assert_design "new connection #{label}, Input"
      show_pane "Transform", width
      assert_design "new connection #{label}"
      show_pane "Output", width
      assert_design "new connection #{label}, Output"
      show_pane "Transform", width

      click_on "Add a step here", match: :first
      assert_design "new connection #{label}, step menu", within: ".editor-popover"
      click_on "Route"
      click_on "+ Case"
      assert_design "new connection #{label}, case menu", within: ".editor-popover"
      find(".menu-item", text: "push").click
      send_keys :escape
      find(".flow-pill", text: "mina", match: :first).click
      assert_design "new connection #{label}, format menu", within: ".editor-popover"
      scroll_to find(".flow-pill[data-anchor]"), align: :center # The audit by touch and by mouse moved it.
      find(".menu-item", text: "UPPER CASE").click
      assert_selector ".editor-menu-applied"
      assert_design "new connection #{label}, format applied", within: ".editor-popover"
      send_keys :escape
      click_on "Fields"
      assert_design "new connection #{label}, pills show fields"
      click_on "Add a field to the message", match: :first
      fill_in "Search fields", with: "nothing"
      assert_text "No field matches."
      assert_design "new connection #{label}, no field matches", within: ".editor-popover"
      send_keys :escape, :escape # the first one empties the field

      show_pane "Input", width
      select LONG_NAME, from: "Source"
      assert_text "No events yet"
      assert_design "new connection #{label}, a source without events"

      page.execute_script "document.querySelector('#connection_transform').value = '{}'"
      click_on "Create connection"
      assert_text "postie cannot save this flow"
      assert_design "new connection #{label}, with an error"

      connect_github JSON.parse(file_fixture("flows/t4.json").read)
      visit connections_path
      find(".list a", text: "github").click
      assert_selector "h1", text: "github to #{LONG_NAME}"
      assert_events
      assert_selector ".flow-each"
      assert_design "edit connection #{label}, with For each"
      all(".flow-each .flow-pill")[1].click
      assert_selector ".editor-menu-applied", count: 2
      assert_design "edit connection #{label}, a field with a link", within: ".editor-popover"
      send_keys :escape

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
      show_pane "Output", width
      check "Bundle a burst"
      assert_text "Below: how that message looks."
      assert_design "edit connection #{label}, with bursts"
    end

    test "a transform in JavaScript #{label} meets the design criteria" do
      record_events
      destination = forward(url: start_endpoint { [ 422, {}, [ "unknown field " * 40 ] ] }.url, sign_in: "bearer", token: "secret")
      Connection.create!(source: sources(:github), destination:, transform: { mode: "javascript", code: "// #{LONG_NAME}\nconsole.log('#{LONG_NAME}')\nreturn { body }" })
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit connections_path
      find(".list a", text: "github").click
      assert_field "JavaScript", with: /return \{ body \}/
      assert_design "code #{label}"
      show_pane "Output", width
      assert_selector "dt", text: "webhook-signature:"
      press_in_head "Send test", width
      assert_selector "[data-test=error]", text: "The test was refused"
      assert_design "code #{label}, Output"
      assert_empty evaluate_script(BROKEN_VALUES), "header values that break although they fit on a line"

      show_pane "Transform", width
      below = -> { find("#code-help").rect.y }
      fill_in "JavaScript", with: "return body.missing.value"
      before = below.call
      assert_selector ".code-error", text: "Line 1: cannot read property 'value' of undefined", wait: 10
      assert_equal before, below.call, "words that come late move what a person presses next"
      assert_design "code #{label}, with an error"
    end
  end

  test "the design criteria find lines that come near each other, boxes off the grid and a state between two steps, and not two pills with a space between them" do
    record_events
    connection = connect_github(sending(*[ { path: "body.sender.login" }, " " ] * 12))
    sign_in_as users(:one)
    emulate(scheme: "light", width: 1280, touch: false)
    visit edit_connection_path(connection)
    assert_selector ".flow-text > .flow-pill", count: 12
    assert_empty design_failures

    {
      ".flow-text > .flow-pill { margin-block: 0 }" => /flow-pill.* 0(\.\d)?px from one of .*flow-pill/,
      ".flow-between { padding-block: 0 }" => /flow-node.* 0px from one of .*flow-add/,
      ".flow-send { border: 0 }" => /badge.* "Sends this event" is a state between the steps/,
      ".page-header > .actions { gap: 4px }" => /button.* 4px from one of .*button/,
      ".editor-pane-header { min-block-size: 0; padding-block: 4px }" => /editor-pane-header.* 5px from one of .*tabs/,
      ".flow-node { padding-inline: 8px }" => /flow-node.* has a padding of 8px beside its border at the right and left, use --inset-8/,
      ".flow-text { min-block-size: 130px }" => /flow-text.* is 130px high, not a multiple of 4px/
    }.each do |defect, words|
      assert_not_empty design_failures(defect).grep(words), defect
    end
  end

  { 1280 => false, 390 => true }.each do |width, touch|
    test "a press just below a text or a pill puts the caret there, not at the end of the message, at #{width}px" do
      record_events
      connection = connect_github(sending(*[ { path: "body.sender.login" }, " and " ] * 12))
      sign_in_as users(:one)
      emulate(scheme: "light", width:, touch:)
      visit edit_connection_path(connection)
      assert_selector ".flow-text > .flow-pill", exact_text: "mina", count: 12

      x, y, *texts = evaluate_script(<<~JS)
        (() => {
          const row = document.querySelector(".flow-text"), gaps = [ ...row.querySelectorAll(".flow-gap") ]
          row.scrollIntoView({ block: "center" })
          const words = document.createRange()
          words.selectNodeContents(gaps[1])
          const { left, width } = words.getClientRects()[0]
          const x = Math.round(left + width / 2), y = Math.round(row.querySelector(".flow-pill").getBoundingClientRect().bottom + 2)
          const here = gaps.filter(gap => [ ...gap.getClientRects() ].some(({ left, right, top, bottom }) => left <= x && x < right && top <= y && y < bottom))
          return [ x, y, ...here.map(gap => gap.dataset.i) ]
        })()
      JS
      page.driver.browser.action.move_to_location(x, y).click.perform

      assert_includes texts, page.active_element["data-i"]

      left, right, above, below = evaluate_script(<<~JS)
        (() => {
          const { left, right, top, bottom } = document.querySelectorAll(".flow-text > .flow-pill")[1].getBoundingClientRect()
          return [ left + 4, right - 4, top - 2, bottom + 2 ].map(Math.round)
        })()
      JS
      { left => "2", right => "4" }.to_a.product([ above, below ]).each do |(x, i), y|
        find(".flow-gap", match: :first).click
        page.driver.browser.action.move_to_location(x, y).click.perform
        assert_equal i, page.active_element["data-i"], "a press at #{x}, #{y}, beside the second pill"
      end

      # A message starts at one place, with a field as well as with a word, and the caret goes before that field too.
      starts_at = ->(part) { evaluate_script("arguments[0].getBoundingClientRect().x - document.querySelector('.flow-text').getBoundingClientRect().x", find(part, match: :first)) }
      assert_equal 8, starts_at[".flow-text > .flow-pill"]
      x, y = evaluate_script("(({ x, y }) => [ Math.round(x) + 4, Math.round(y) + 20 ])(document.querySelector('.flow-text').getBoundingClientRect())")
      page.driver.browser.action.move_to_location(x, y).click.perform
      send_keys "By"
      assert_equal "By", find(".flow-gap", match: :first).text
      assert_equal 8, starts_at[".flow-gap"]
    end
  end

  test "a user shapes the request of an endpoint in JavaScript, tests it, and saves it" do
    record_events
    endpoint = start_endpoint
    destination = forward(url: "#{endpoint.url}/hooks", sign_in: "bearer", token: "a-secret")
    push = sources(:github).events.newest_first.find { it.headers["x-github-event"] == "push" }
    sign_in_as users(:one)

    visit new_connection_path
    select "github", from: "Source"
    select "billing", from: "Destination"
    assert_events
    assert_selector ".output-request-line", text: "POST #{endpoint.url}/hooks"
    assert_selector "dd", text: "Bearer ••••••••"
    assert_no_text "a-secret"

    click_on "JavaScript"
    assert_field "JavaScript", with: /\Areturn \{ body: text\(body\) \}/
    fill_in "JavaScript", with: 'return headers["x-github-event"] === "push" ? { body: { by: body.pusher.name }, path: `/${source.name}` } : null'
    assert_marks "push" => "Sends", "issues · opened" => "Skips"
    assert_selector ".output-status", text: "The code returned nothing, so postie sends nothing."
    find(".editor-event", text: "push").click
    assert_selector ".output-request-line", text: "POST #{endpoint.url}/hooks/github"
    shown = find(".output-body").text
    assert_text "The body is laid out here for reading. The signature is of the body as postie sends it."

    assert_no_difference -> { Connection.count + Delivery.count } do
      click_on "Send test"
      assert_selector "[data-test=send]", text: "Test accepted"
    end
    assert_text "The endpoint answered 200 OK."
    request = endpoint.requests.pop(true)
    assert_equal [ "/hooks/github", JSON.parse(shown), "Bearer a-secret" ], [ request.path, JSON.parse(request.body), request.headers["authorization"] ]
    assert signed?(request, destination.signing_secret)
    assert_no_text "That was for an earlier version"

    click_on "Create connection"
    assert_text "github is connected to billing"
    perform_enqueued_jobs { post_hook push }
    assert_equal [ "/hooks/github", JSON.parse(shown) ], endpoint.requests.pop(true).then { [ it.path, JSON.parse(it.body) ] }

    visit connections_path
    click_on "github to billing"
    assert_field "JavaScript", with: /\Areturn headers/
    assert_marks "push" => "Sends", "issues · opened" => "Skips"
    click_on "Visual"
    assert_text "Code does not turn back into steps"
    assert_selector ".flow-send"
    assert_text "That was for an earlier version", count: 0
    click_on "JavaScript"
    assert_field "JavaScript", with: /\Areturn headers/

    fill_in "JavaScript", with: "return null"
    assert_marks "push" => "Skips"
    click_on "Save"
    assert_selector "dialog", text: "Now push goes to billing."
    click_on "Save anyway"
    assert_text "Updated github to billing."
  end

  test "Slack gets a test of a flow that is not saved, and the result says when it is about something else" do
    record_events
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_selector ".output-message-body", text: "Saved"
    find(".flow-gap").send_keys(" not yet")
    execute_script "arguments[0].click(); arguments[0].click()", find_button("Send test")
    assert_selector "[data-test=send]", text: "Test delivered\nSlack answered 200 OK."
    assert_equal [ "Saved not yet" ], texts_sent_to(slack)
    assert_equal sending("Saved"), connection.reload.transform

    find(".flow-gap").send_keys("!")
    assert_selector "[data-test=send]", text: "That was for an earlier version or another event."
    execute_script "document.querySelector('[data-test]').heard = true"
    find(".flow-gap").send_keys("!")
    assert_selector ".output-message-body", text: "Saved not yet!!"
    assert evaluate_script("document.querySelector('[data-test]').heard"), "a screen reader hears the same result again"

    destinations(:deploys).update!(webhook_url: "#{slack.url}/status/404")
    find_button("Send test").send_keys :enter
    assert_selector "[data-test=error]", text: "The test was refused\nSlack answered 404 Not Found. Nothing is at this URL."
    assert_equal find_button("Send test"), page.active_element
    cdp "Input.dispatchKeyEvent", type: "keyDown", key: "Enter", code: "Enter", text: "\r", windowsVirtualKeyCode: 13, autoRepeat: true
    assert_selector "[data-test=error]", wait: 0 # a key that is held down sends no other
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
    assert_text "New events wait here until you resume, each for up to 90 days."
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
    perform_enqueued_jobs { Delivery.recover }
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
      read_again
      assert_equal rows, all(".list-item").map { it.rect.y }, "a row that was left moves the ones below it"
    end
  end

  test "a pause in the editor keeps what the user did not save" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-gap").send_keys(" not yet")
    assert_selector ".output-message-body", text: "Saved not yet"
    click_on "Pause"
    assert_button "Resume"
    assert_button "Send test", wait: 0 # before the page reads itself again
    assert_text "New events wait here until you resume, each for up to 90 days."
    assert connection.reload.paused?
    assert_selector ".output-message-body", text: "Saved not yet"
    assert_selector "button[aria-label='Resume, github to deploys']:focus"

    # An error page, such as that of a server that restarts, leaves the head as it is. In one step, since a page that reads itself
    # again gives the form its own address back.
    execute_script "Object.assign(arguments[0].form, { method: 'get', action: '/500.html' }); arguments[0].click()", find_button("Resume")
    assert_text "postie did not answer. Try again."
    assert_button "Save", wait: 0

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
        read_again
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

  test "the page of a connection follows what others and its destination do, and leaves alone what a user works on" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    find(".flow-gap").send_keys(" not yet", :left, :left, :left)
    assert_selector ".output-message-body", text: "Saved not yet"
    focused = page.active_element

    panes = -> { find(".editor-panes").rect.y }
    before = panes.call
    connection.pause
    assert_selector ".page-header", text: /Paused.*Resume/m, wait: CATCH_UP
    assert_selector ".shell-place", text: "1 of 1 paused"
    send_keys "ever "
    assert_selector ".output-message-body", text: "Saved not ever yet"
    assert_equal focused, page.active_element

    page.execute_script "document.querySelector('.editor').dataset.pane = 'output'"
    connection.resume
    assert_button "Pause", wait: CATCH_UP
    assert_no_selector ".page-header .badge"
    go_down connection
    assert_selector ".page-header .badge[title^='deploys down since']", text: "Retrying", wait: CATCH_UP
    assert_equal before, panes.call, "news of the connection moves what a person works on"
    assert_selector ".editor[data-pane=output]"
    assert_selector ".output-message-body", text: "Saved not ever yet"

    refresh
    assert_selector ".page-header-words", text: "deploys down since"
    before = panes.call
    Delivery.delete_all
    connection.destination.update!(health: "up")
    connection.touch
    assert_no_selector ".page-header .badge", wait: CATCH_UP
    assert_no_selector ".page-header-words"
    assert_equal before, panes.call, "news of the connection moves what a person works on"
  end

  test "a user keeps what they typed when someone else deletes the connection" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again
    find(".flow-gap").send_keys(" not yet")
    page.execute_script "window.answers = []; document.addEventListener('turbo:before-fetch-response', (event) => answers.push(event.detail.fetchResponse.response.url))"

    connection.destroy!

    # The page goes on to ask, for all that it knows is that this answer was not its own.
    Timeout.timeout(2 * CATCH_UP) { sleep 0.1 until page.evaluate_script("answers").many? { it.include?(changes_path) } }
    assert_current_path edit_connection_path(connection)
    assert_selector ".output-message-body", text: "Saved not yet"
  end

  test "a user sees why the page of a connection cannot save their flow, also after it reads itself again" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again

    page.execute_script "document.querySelector('#connection_transform').value = '{}'"
    click_on "Save"
    assert_text "postie cannot save this flow"
    assert_events

    read_again
    assert_text "postie cannot save this flow"
  end

  test "a user sees why postie refuses their flow, also when the page reads itself again while the answer is on its way" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    read_again
    page.execute_script "document.querySelector('#connection_transform').value = '{}'"
    cdp "Network.enable"
    cdp "Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: 8.kilobytes, uploadThroughput: -1

    click_on "Save"
    Connection.create!(source: sources(:shop), destination: destinations(:deploys), transform: sending("Meanwhile"))

    assert_text "postie cannot save this flow", wait: 30 # the answer takes several seconds to arrive
  ensure
    cdp "Network.disable"
  end

  test "a notice stays when its page reads itself again" do
    connection = connect_github(sending("Hello"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    click_on "Save"
    assert_text "Updated github to deploys."

    read_again

    assert_text "Updated github to deploys."
    click_on "Destinations"
    assert_no_text "Updated github to deploys."
  end

  test "a user bundles a burst, and the editor shows the message as Slack gets it" do
    record_events
    forward(url: "https://api.example.com/hooks")
    connection = connect_github(sending({ path: "headers.x-github-event" }, " <!here>\nand more"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    within(".bursts") do
      assert_text "Off: each event goes to deploys as a message of its own."
      assert_no_selector ".output-message"
      check "Bundle a burst"
      assert_text "The first 5 events in a minute go to deploys one by one. Any more wait until that time is over, and then go together as one message that lists up to 10 of them. Below: how that message looks."
      select "10", from: "More than"
      select "15 minutes", from: "events within"
      assert_text "The first 10 events in 15 minutes go to deploys one by one."

      lines = sources(:github).events.newest_first.limit(12).reverse.map { Transform.run(connection.transform, it.envelope, "slack", line: true).line }
      assert_equal Transform.bundle(lines, "slack", source: "github", seconds: 900)["text"].gsub("&lt;", "<").gsub("&gt;", ">"), find(".output-message-body").text
    end

    select "billing", from: "Destination"
    assert_text "No bundles here: the endpoint reads one event from each request."
    assert_no_field "Bundle a burst", disabled: :all
    assert_no_selector ".bursts .output-message"
    select "deploys", from: "Destination"
    assert_checked_field "Bundle a burst"
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_equal [ 10, 900 ], connection.reload.values_at(:bundle_over, :bundle_within)

    visit edit_connection_path(connection)
    uncheck "Bundle a burst"
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_nil connection.reload.bundle_over
  end

  test "a flow and its code keep their changes when the user goes back and forth" do
    record_events
    forward(url: "https://api.example.com/hooks")
    sign_in_as users(:one)

    visit new_connection_path
    select "deploys", from: "Destination"
    select "github", from: "Source"
    assert_selector ".output-message-body", text: "pull_request by mina in acme/rd-site"
    click_on "JavaScript"
    assert_text "This flow became code."
    assert_selector ".output-message-body", text: "pull_request by mina in acme/rd-site"

    # Code that nobody changed follows the flow to another kind of destination.
    select "billing", from: "Destination"
    assert_field "JavaScript", with: /\Areturn \{ body: `/
    select "deploys", from: "Destination"
    assert_field "JavaScript", with: /\Areturn \{ text: `/

    fill_in "JavaScript", with: "return { text: 'Mine' }"
    assert_selector ".output-message-body", text: "Mine"
    click_on "Back to the flow"
    assert_selector ".output-message-body", text: "pull_request by mina"
    click_on "JavaScript"
    assert_field "JavaScript", with: "return { text: 'Mine' }"

    click_on "Visual"
    all(".flow-gap").last.send_keys("!")
    click_on "JavaScript"
    assert_field "JavaScript", with: /full_name\)\}!`/
  end

  test "each kind of destination gives back what the user made for it" do
    record_events
    forward(url: "https://api.example.com/hooks")
    value = ->(path, *fns) { { "path" => path, "fns" => fns } }
    transform = { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "text" => [
      { "t" => "token", "token" => "here" }, { "t" => "text", "text" => " " },
      { "t" => "value", "value" => value.("body.repository.full_name", { "fn" => "link", "url" => value.("body.repository.html_url") }) }, { "t" => "text", "text" => " at " },
      { "t" => "value", "value" => value.("event.received_at", { "fn" => "localTime" }) }
    ] } } ] }
    connection = connect_github(transform)
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    message = find(".output-message-body", text: "@here acme/rd-site at ").text

    select "billing", from: "Destination"
    assert_selector ".output-body", text: "acme/rd-site at "
    assert_no_selector ".output-message-body"
    assert_selector ".editor-notice", exact_text: "HTTP endpoint has no @here, so the message goes without. Switch back to Slack and it is there again."
    select "deploys", from: "Destination"
    assert_selector ".output-message-body", exact_text: message
    assert_no_selector ".editor-notice", text: "no @here", wait: 0 # A notice goes by itself.
    assert_no_text "This is the transform you had", wait: 0

    select "billing", from: "Destination"
    all(".flow-gap").last.send_keys(" for billing")
    assert_selector ".output-body", text: "for billing"
    select "deploys", from: "Destination"
    assert_text "This is the transform you had for Slack. Switch back to HTTP endpoint for the one you just left."
    assert_selector ".output-message-body", exact_text: message
    select "billing", from: "Destination"
    assert_selector ".output-body", text: "for billing"

    select "deploys", from: "Destination"
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_equal transform, connection.reload.transform
  end

  test "each kind of destination gives back its code" do
    record_events
    forward(url: "https://api.example.com/hooks")
    connection = connect_github({ "mode" => "javascript", "code" => "return { text: slack.mention('here') }" })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_selector ".output-message-body", text: "@here"
    select "billing", from: "Destination"
    assert_selector ".code-error", text: "slack"
    fill_in "JavaScript", with: "return { body }"
    select "deploys", from: "Destination"
    assert_field "JavaScript", with: "return { text: slack.mention('here') }"
    assert_selector ".output-message-body", text: "@here"
    select "billing", from: "Destination"
    assert_field "JavaScript", with: "return { body }"
  end

  test "a user types on in code while the events arrive, and sees its size once it comes near the limit, the same after a reload" do
    record_events
    connection = connect_github({ mode: "javascript", code: "return null" })
    sign_in_as users(:one)

    with_events_held do
      visit edit_connection_path(connection)
      assert_text "Loading the recent events…"
      find_field("JavaScript").send_keys(:end, " // <b>")
      execute_script "window.release()"
      assert_events
      send_keys " & on"
    end
    assert_field "JavaScript", with: "return null // <b> & on"
    assert_no_selector ".editor-size", text: "KB"
    fill_in "JavaScript", with: "return null // #{"<b>" * 17_000}"
    size = "#{(JSON.generate(mode: "javascript", code: "return null // #{"<b>" * 17_000}").bytesize / 1024.0).round(1)} KB of 64 KB"
    assert_selector ".editor-size", exact_text: size

    click_on "Save"
    assert_text "Updated github to deploys.", wait: CATCH_UP
    visit edit_connection_path(connection)
    assert_selector ".editor-size", exact_text: size
  end

  test "the page stays where the user scrolled when the events arrive after a button above the flow" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    cdp "Emulation.setDeviceMetricsOverride", width: 844, height: 390, deviceScaleFactor: 1, mobile: false

    with_events_held do
      visit edit_connection_path(connection)
      assert_text :all, "Loading the recent events…"
      find_button("Fields").send_keys :enter
      execute_script "scrollTo(0, document.documentElement.scrollHeight)"
      scrolled = evaluate_script("scrollY")
      assert_operator scrolled, :>, 0

      execute_script "window.release()"
      assert_events
      assert_equal "Fields", page.active_element.text
      assert_equal scrolled, evaluate_script("scrollY")
    end
  end

  test "the page stays where the user scrolled when a choice leaves the caret in a message further down" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)
    cdp "Emulation.setDeviceMetricsOverride", width: 844, height: 390, deviceScaleFactor: 1, mobile: false

    visit edit_connection_path(connection)
    assert_selector ".flow-send .flow-pill", text: "mina", visible: :all
    all(".flow-gap").last.click
    scroll_flow 0
    execute_script "scrollTo(0, 0)"
    find(".flow-rule .flow-pill", match: :first).click
    scrolled = evaluate_script("scrollY")
    assert_operator scrolled, :<, evaluate_script("document.documentElement.scrollHeight - innerHeight")
    find(".editor-popover .menu-item", text: "UPPER CASE").click
    assert_selector ".editor-menu-applied"
    assert_equal scrolled, evaluate_script("scrollY")
    assert_equal all(".flow-gap").last, page.active_element
  end

  test "Tab indents code, and Escape then Tab leaves it" do
    connection = connect_github({ mode: "javascript", code: "return null" })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find_field("JavaScript").send_keys(:home, :tab)
    assert_field "JavaScript", with: "  return null"
    send_keys :escape, :tab
    assert_not_equal "TEXTAREA", page.active_element.tag_name.upcase
    assert_field "JavaScript", with: "  return null"
    find_field("JavaScript").send_keys(:tab)
    assert_field "JavaScript", with: "  return null  "
  end

  test "Output says when it waits for the server, and forgets that postie did not answer" do
    record_events
    forward(url: "https://api.example.com/hooks")
    connection = connect_github({ mode: "javascript", code: "return { text: 'First' }" })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_selector ".output-message-body", text: "First"
    assert_no_text "Updating…"
    # Only what the editor asks the server. The page also reads itself again meanwhile.
    execute_script "window.asked = window.fetch; window.fetch = (url, options) => options?.method === 'POST' ? new Promise((_, fail) => { window.fail = fail }) : window.asked(url, options)"
    fill_in "JavaScript", with: "return { text: 'Second' }"
    assert_selector ".output[aria-busy=true] .output-message-body", text: "First"
    assert_text "Updating…"
    assert evaluate_async_script("const done = arguments[0]; const wait = () => window.fail ? done(true) : setTimeout(wait, 20); wait()")
    execute_script "window.fail(new Error())"
    assert_text "postie could not run this. Reload the page to try again."
    assert_no_text "Updating…"

    click_on "Visual"
    assert_selector ".output-message-body", text: "New event from github"
    click_on "JavaScript"
    execute_script "window.fetch = window.asked"
    fill_in "JavaScript", with: "return { text: 'Third' }"
    assert_selector ".output[aria-busy=false] .output-message-body", text: "Third"
  end

  test "a user builds a flow from the starter, saves it, and Slack gets what the editor showed" do
    record_events
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    push = newest("push")
    sign_in_as users(:one)

    click_on "Connections"
    click_on "New connection"
    select "github", from: "Source"
    assert_events
    assert_selector ".output-status", text: "Send · pull_request · closed ##{newest.id}"
    assert_selector ".output-message-body", text: "pull_request by mina in acme/rd-site"

    # A Route takes the starter's Send into Everything else, and gives it back when it goes. Without it, other events are skipped.
    click_on "Add a step here", match: :first
    click_on "Route"
    within(".flow-route") { click_on "Delete this step" }
    assert_no_selector ".flow-route"
    assert_selector ".output-message-body", text: "pull_request by mina in acme/rd-site"
    click_on "Add a step here", match: :first
    click_on "Route"
    within(".flow-otherwise") { click_on "Delete this step" }
    click_on "+ Case"
    within(".editor-popover") do
      assert_selector ".menu-item", text: "push", count: 1
      find(".menu-item", text: "push").click
    end
    send_keys :escape
    assert_selector ".flow-kinds", exact_text: "takes push"
    assert_selector ".flow-otherwise .flow-kinds", exact_text: "takes all but push"
    assert_selector ".flow-mark-no", count: 1
    assert_selector ".flow-otherwise .flow-case", text: "Skipped here: no Send"
    within(".flow-otherwise") { click_on "Add a step here" }
    click_on "Only continue if"
    assert_selector ".flow-otherwise .flow-filter", text: "Skipped at the end: no Send"
    assert_no_selector ".flow-otherwise .flow-case", text: "no Send"
    within(".flow-otherwise") { click_on "Delete this step" }
    assert_selector ".output-status", text: "Skip · pull_request · closed"

    within(".flow-branch:not(.flow-otherwise)") { click_on "Add a field to the message" }
    within(".editor-popover") do
      fill_in "Search fields", with: "pusher.name"
      find(".menu-item", text: "pusher.name").click
    end
    send_keys " pushed to main"

    find(".editor-event", text: "push").click
    assert_selector ".flow-mark-ok", count: 1
    assert_selector ".flow-send", text: "Sends this event"
    assert_selector ".output-status", text: "Send · push ##{push.id}"
    assert_selector ".output-message-body", text: "#{push.payload["pusher"]["name"]} pushed to main"

    click_on "Create connection"
    assert_text "github is connected to deploys"

    perform_enqueued_jobs do
      post_hook push
      post_hook sources(:github).events.find { it.headers["x-github-event"] == "issues" }
    end
    assert_equal [ "#{push.payload["pusher"]["name"]} pushed to main" ], texts_sent_to(slack)
    assert_equal %w[ delivered skipped ], Delivery.order(:id).pluck(:status)
  end

  test "a person writes a rule on a kind and on a value, sees what passes it and what does not, and saves it" do
    receive = ->(type, **object) { sources(:shop).receive Webhook.new(body: { object: "event", type:, data: { object: } }.to_json) }
    invoice = receive["invoice.paid"]
    large, *, charge = [ 20_000, 100, 200, 300, 400 ].map { receive["charge.succeeded", amount: it] }
    rule = { value: { path: "body.type", fns: [] }, op: "is", right: "invoice.paid" }
    connection = Connection.create!(source: sources(:shop), destination: destinations(:deploys), transform: sending("Paid").tap { it["steps"].unshift({ id: "f1", type: "filter", match: "all", rules: [ rule ] }) })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_selector ".output-status", text: "Send · invoice.paid ##{invoice.id}"
    assert_selector ".flow-kinds", exact_text: "invoice.paid passes"
    assert_marks "invoice.paid" => "Sends", "charge.succeeded" => "Skips"
    find(".editor-event", text: "charge.succeeded").click
    assert_selector ".output-status", text: "Skip · charge.succeeded ##{charge.id}"
    assert_selector ".flow-filter", text: "Skipped here"

    find("[aria-label=Check]").select "is not empty"
    assert_no_selector "[aria-label=Value]"
    find("[aria-label=Check]").select "is"
    assert_equal "invoice.paid", find("[aria-label=Value]").value
    find("[aria-label=Value]").set "charge.succeeded"
    assert_selector ".flow-kinds", exact_text: "charge.succeeded passes"
    find(".editor-event[data-event='#{invoice.id}']").click
    click_on "+ Rule"
    find(".menu-item", text: /\Atype\b/).click
    assert_equal "charge.succeeded, invoice.paid", find("[aria-label=Value]").value
    assert_selector ".flow-kinds", exact_text: "everything here passes"
    send_keys "x"
    assert_equal "charge.succeeded, x", find("[aria-label=Value]").value
    2.times { send_keys [ command_key, "z" ] }
    assert_equal "charge.succeeded", find("[aria-label=Value]").value
    send_keys ", refund.created"
    find("[aria-label=Check]").select "contains"
    assert_selector ".flow-kinds", exact_text: "nothing here passes any more"
    find("[aria-label=Check]").select "is one of"
    assert_selector ".flow-kinds", exact_text: "charge.succeeded passes"
    find(".editor-event[data-event='#{charge.id}']").click
    click_on "+ Rule"
    fill_in "Search fields", with: "amount"
    find(".menu-item", text: "amount").click
    within ".flow-rule:last-child" do
      assert_equal %w[ is 400 ], all("[aria-label=Check], [aria-label=Value]").map(&:value)
      find("[aria-label=Check]").select "greater than"
      find("[aria-label=Value]").set "90000"
    end
    click_on "Save"
    assert_selector "dialog", text: "Now invoice.paid goes to deploys. After this change, no event in Input would."
    click_on "Keep editing"
    assert_selector ".flow-kinds", exact_text: "nothing here passes any more"
    find("[aria-label=Match]").select "any of"
    assert_selector ".flow-kinds", exact_text: "charge.succeeded passes"
    find("[aria-label=Match]").select "all of"
    assert_selector ".flow-kinds", exact_text: "nothing here passes any more"
    find(".flow-rule:last-child [aria-label=Value]").set "10000"
    assert_selector ".flow-kinds", exact_text: "some charge.succeeded pass"
    assert_selector ".output-status", text: "Skip · charge.succeeded ##{charge.id}"
    click_on "Save", exact: true
    assert_text "Updated shop to deploys."

    assert_equal [ %w[ charge.succeeded refund.created ], "10000" ], connection.reload.transform.dig("steps", 0, "rules").pluck("right")
    visit edit_connection_path(connection)
    assert_selector ".output-status", text: "Send · charge.succeeded ##{large.id}"
    assert_selector ".editor-event[aria-current=true][data-event='#{large.id}']"
  end

  test "the editor shows the values of an event as text, and only the payload has them escaped for Slack" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    title = "R&D page shows <b> tags"
    issue = sources(:github).events.find { it.payload.dig("issue", "title") == title }
    sign_in_as users(:one)

    visit edit_connection_path(connection, event_id: issue.id)
    assert_selector ".output-status", text: "Send · issues · opened ##{issue.id}"
    assert_selector ".flow-pill", text: "#{title} ↗"
    assert_selector ".output-message-body", text: "New issue #46 #{title} by mina"
    assert_selector ".output-message-body a", exact_text: title
    assert_selector ".output-payload", text: "|R&amp;D page shows &lt;b&gt; tags>"
    assert_no_selector ".editor b, .output-message-body b"

    find(".flow-pill", text: title).click
    assert_selector ".editor-popover .menu-item", text: /UPPER CASE\s+R&D PAGE SHOWS <B> TAGS ↗/
    send_keys :escape
    within(all(".flow-case")[1]) { click_on "+ Rule" }
    fill_in "Search fields", with: "issue.title"
    find(".menu-item", text: "title").click
    assert_selector ".flow-rule .flow-left", exact_text: title
  end

  test "the text after a For each takes the caret and what the user types" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t4.json").read))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".editor-event", text: "push").click
    find(".flow-each + .flow-gap").click
    send_keys "Pushed with postie"
    assert_selector ".output-message-body", text: /\S\s*Pushed with postie\z/
    parts = JSON.parse(find("#connection_transform", visible: :all).value).dig("steps", 1, "fields", "text")
    assert_equal [ "each", { "t" => "text", "text" => "Pushed with postie" } ], [ parts[-2]["t"], parts[-1] ]

    # The For each goes with Select All, and the text has its full height also without the caret.
    height = -> { evaluate_script("document.activeElement.closest('.flow-text').clientHeight") }
    send_keys [ command_key, "a" ], :backspace
    before = height.call
    find("h2", text: "Output").click
    assert_no_selector ".flow-each"
    assert_equal before, evaluate_script("document.querySelector('[data-empty]').clientHeight")
  end

  test "the format menu offers to cut the start that most recent values share" do
    record_events
    connection = connect_github(sending({ path: "body.ref" }))
    push = sources(:github).events.newest_first.find { it.payload["ref"] == "refs/heads/design/font" }
    sign_in_as users(:one)

    visit edit_connection_path(connection, event_id: push.id)
    find(".flow-pill", text: "refs/heads/design/font").click
    find(".menu-item", text: 'Text after "refs/heads/"').click
    assert_selector ".flow-pill", text: "design/font"
    assert_selector ".output-message-body", exact_text: "design/font"
  end

  test "a rule on an empty list starts as is empty, so it matches the event it came from" do
    record_events
    connection = connect_github(sending("Pushed"))
    push = sources(:github).events.find { it.payload["commits"] == [] }
    sign_in_as users(:one)

    visit edit_connection_path(connection, event_id: push.id)
    click_on "Add a step here", match: :first
    click_on "Only continue if"
    click_on "+ Rule"
    fill_in "Search fields", with: "commits"
    find(".menu-item[data-field='body.commits']").click
    assert_equal "is empty", find(".flow-rule select").value
    assert_selector ".flow-rule .flow-mark-ok"
  end

  test "a message that the user clears shows its hint again" do
    record_events
    connection = connect_github(sending)
    hint = -> { evaluate_script("getComputedStyle(document.querySelector('.flow-send .flow-text'), '::before').content") }
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    assert_equal '"Write the message, or drag a field here."', hint.call
    assert_selector ".flow-send", text: "Error: Slack needs text, and the text is empty."
    find(".flow-send .flow-text").click
    send_keys "x"
    assert_equal "none", hint.call
    send_keys :backspace
    assert_equal '"Write the message, or drag a field here."', hint.call
  end

  test "one Enter in a message is one line break, in the editor and in Slack" do
    record_events
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    lines = -> { (evaluate_script("document.querySelector('.flow-send .flow-text').clientHeight") / 24.0).floor }
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    send_keys :end, :enter
    assert_equal [ 2, [ "Push by \n" ] ], [ lines.call, message_texts ]
    send_keys "Hi "
    all(".flow-gap").last.click
    send_keys "!", :enter
    assert_equal [ 3, [ "Push by \nHi ", "!\n" ] ], [ lines.call, message_texts ]
    send_keys "Bye"
    assert_equal [ 3, [ "Push by \nHi ", "!\nBye" ] ], [ lines.call, message_texts ]

    # A click beside the texts puts the caret at the end.
    find(".flow-gap", text: "Hi").click
    row = find(".flow-send .flow-text")
    row.click(x: row.evaluate_script("this.clientWidth") / 2 - 8, y: row.evaluate_script("this.clientHeight") / 2 - 8)
    send_keys "."
    click_on "Send test"
    assert_selector "[data-test=send]", text: "Test delivered"
    assert_equal [ "Push by \nHi mina!\nBye." ], texts_sent_to(slack)
  end

  test "a new last line of a message goes where the one before it was" do
    record_events
    connection = connect_github(sending("Title\nword", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Title").click
    send_keys :down, :end, *[ :backspace ] * 4, "new"
    assert_equal [ "Title\nnew" ], message_texts
  end

  test "the caret stays in the text at its end, and an emptied text takes the next word" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    # An input method in Safari writes over a selection before the page hears of the key.
    in_text = -> { evaluate_script("!getSelection().containsNode(document.activeElement.lastChild, true)") }
    text = find(".flow-gap", text: "Push by")
    page.driver.browser.action.move_to(text.native).click_and_hold.move_by(60, 0).release.perform
    assert in_text.call, "the selection goes past the text after the mouse"

    text.click
    send_keys :end, :right, :backspace, :enter, :delete, "of"
    assert_equal [ "Push by\nof" ], message_texts
    # The second key can go down before the first one is up again.
    page.driver.browser.action.key_down(:arrow_right).key_down(:backspace).key_up(:arrow_right).key_up(:backspace).perform
    assert_equal [ "Push by\no" ], message_texts
    send_keys [ :shift, :right ]
    assert in_text.call, "the selection goes past the text after a key"
    send_keys [ command_key, "a" ], :backspace
    assert_equal [], message_texts
    send_keys :enter, "From "
    assert_equal [ "\nFrom " ], message_texts
  end

  test "a text that the user cuts holds no line break that the message does not have" do
    record_events
    connection = connect_github(sending("Pushed by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Pushed by").click
    # WebKit does so when the user picks Cut in a menu.
    execute_script <<~JS
      const text = document.activeElement
      text.replaceChildren(document.createElement("br"))
      text.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "deleteByCut" }))
    JS
    assert_no_selector ".flow-gap br", visible: :all
    send_keys "By ", :enter
    assert_equal [ "By \n" ], message_texts
    # Or when the user pastes over all.
    execute_script <<~JS
      const text = document.activeElement
      text.replaceChildren("To ")
      text.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromPaste" }))
    JS
    send_keys :end, :enter
    assert_equal [ "To \n" ], message_texts
  end

  test "Select All takes the whole message with its fields, and an undo brings it back" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }, " to ", { path: "body.repository.name" }))
    message = [ "Push by ", " to " ]
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    plain = background_of(".flow-send .flow-text")
    send_keys [ command_key, "a" ]
    assert_not_equal plain, background_of(".flow-send .flow-text")
    send_keys "N"
    assert_equal [ [ "N" ], 0 ], [ message_texts, message_pills.size ]
    assert_equal plain, background_of(".flow-send .flow-text")
    row = find(".flow-send .flow-text")
    row.click(x: row.evaluate_script("this.clientWidth") / 2 - 8, y: row.evaluate_script("this.clientHeight") / 2 - 8)
    send_keys "o"
    assert_equal [ "No" ], message_texts
    send_keys [ command_key, "z" ], [ command_key, "z" ]
    assert_selector ".flow-send .flow-pill", count: 2
    assert_no_button "Back to your draft"
    assert_equal message, message_texts
    send_keys [ command_key, :shift, "z" ]
    assert_no_selector ".flow-send .flow-pill"
    assert_equal [ "N" ], message_texts
    # All is selected again after an undo, as in any text.
    send_keys [ command_key, "z" ], "M"
    assert_equal [ [ "M" ], 0 ], [ message_texts, message_pills.size ]
    send_keys [ command_key, "z" ]
    assert_selector ".flow-send .flow-pill", count: 2

    # From the empty text at the end, where a browser has nothing to select or to undo.
    all(".flow-gap").last.click
    send_keys [ command_key, "a" ], :backspace
    assert_no_selector ".flow-send .flow-pill"
    assert_selector ".flow-text[data-empty]"
    send_keys [ command_key, "z" ]
    assert_selector ".flow-send .flow-pill", count: 2
    assert_equal message, message_texts

    send_keys [ command_key, "a" ], [ command_key, "x" ]
    assert_no_selector ".flow-send .flow-pill"
    send_keys [ command_key, "v" ]
    assert_equal [ "Push by mina to rd-site" ], message_texts
  end

  test "a new message after Select All is a text like any other, and the old one comes back" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    all(".flow-gap").last.click
    send_keys [ command_key, "a" ], "No", :backspace, :home, :backspace, "A "
    assert_equal [ "A N" ], message_texts
    click_on "Add a field to the message"
    find(".editor-popover .menu-item", match: :first).click
    assert_equal [ "A ", "N" ], message_texts
    # The new field ended the undo.
    click_on "Back to your draft"
    assert_equal [ [ "Push by " ], 1 ], [ message_texts, message_pills.size ]

    all(".flow-gap").last.click
    send_keys [ command_key, "a" ], :enter, "New"
    # It is the only text now.
    send_keys [ command_key, "a" ]
    assert_no_selector ".flow-text[data-all]"
    send_keys :backspace
    assert_equal [], message_texts
    send_keys [ command_key, "z" ]
    assert_equal [ [ "\nNew" ], 0 ], [ message_texts, message_pills.size ]
    send_keys [ command_key, :shift, "z" ]
    assert_equal [ [], 0 ], [ message_texts, message_pills.size ]
  end

  test "an undo tells the old message from the new one when the user typed the same in both" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    message = -> { [ message_texts, message_pills.size ] }
    back, again = [ command_key, "z" ], [ command_key, :shift, "z" ]
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    send_keys :end, "to "
    all(".flow-gap").last.click
    send_keys "ab", [ command_key, "a" ], "abc", back
    assert_equal [ [ "ab" ], 0 ], message.call
    send_keys back, back
    assert_equal [ [ "Push by to ", "ab" ], 1 ], message.call
    send_keys back
    assert_equal [ [ "Push by to ", "a" ], 1 ], message.call
    send_keys again
    assert_equal [ [ "Push by to ", "ab" ], 1 ], message.call
    send_keys again
    assert_equal [ [ "a" ], 0 ], message.call

    send_keys back, :right, "c"
    assert_equal [ [ "Push by to ", "abc" ], 1 ], message.call
    send_keys back, again
    assert_equal [ [ "Push by to ", "abc" ], 1 ], message.call
    send_keys *[ back ] * 6
    assert_equal [ [ "Push by " ], 1 ], message.call

    # Chrome selects the line break that comes back, but says that the selection is collapsed.
    all(".flow-gap").last.click
    send_keys :enter, [ command_key, "a" ], :backspace, :enter, back, back
    assert_equal [ [ "Push by ", "\n" ], 1 ], message.call
  end

  test "typing goes on in the text after a click or a key that moves the caret, also after Select All" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    send_keys [ command_key, "a" ], :right, "a "
    assert_equal [ "Push by a " ], message_texts
    send_keys [ command_key, "a" ]
    find(".flow-gap", text: "Push by").click
    assert_no_selector ".flow-text[data-all]"
    send_keys :end, "b "
    assert_equal [ "Push by a b " ], message_texts
    send_keys [ command_key, "a" ]
    assert_selector ".flow-text[data-all]"
    find("h2", text: "Output").click
    assert_no_selector ".flow-text[data-all]"
    assert_selector ".flow-send .flow-pill", count: 1

    # A Backspace takes away a letter, and in an empty text the field before it.
    all(".flow-gap").last.click
    send_keys "c", :backspace
    assert_selector ".flow-send .flow-pill", count: 1
    send_keys [ command_key, "a" ], :escape, :backspace
    assert_no_selector ".flow-send .flow-pill"
    assert_equal [ "Push by a b " ], message_texts
  end

  test "a Mac moves the caret with Control, and Select All goes by the place of the key on another layout" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)
    cdp "Emulation.setUserAgentOverride", userAgent: evaluate_script("navigator.userAgent"), platform: "MacIntel"

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    press "ф", "KeyA", modifiers: 4
    assert_selector ".flow-text[data-all]"
    send_keys [ :control, "e" ]
    assert_no_selector ".flow-text[data-all]"
    send_keys "x"
    assert_selector ".flow-send .flow-pill", count: 1
  ensure
    cdp "Emulation.setUserAgentOverride", userAgent: ""
  end

  test "a call that a person types becomes the one of the @ menu when the word ends, and an undo makes it text again" do
    record_events
    connection = connect_github(sending("Old @here by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Old").click
    send_keys :end, "@herebyx", :backspace, " "
    assert_no_selector ".flow-token", wait: 0
    all(".flow-gap").last.click
    send_keys " @here"
    assert_selector ".output-message-body .output-mention", exact_text: "@here"
    assert_no_selector ".flow-token", wait: 0
    send_keys ", go"
    assert_selector ".flow-token", exact_text: "@here"
    assert_equal [ "Old @here by @hereby ", " ", ", go" ], message_texts

    send_keys [ command_key, "z" ], [ command_key, "z" ], [ command_key, "z" ]
    send_keys [ command_key, "z" ]
    assert_no_selector ".flow-token"
    assert_equal [ "Old @here by @hereby ", " @here," ], message_texts
    send_keys " all"
    find("h1").click
    assert_no_selector ".flow-token", wait: 0
    click_on "Insert a mention"
    find(".menu-item", text: "@channel").click
    assert_equal [ "Old @here by @hereby ", " @here, all " ], message_texts
  end

  test "a call that a person types last becomes one when they leave the text, and one that they paste stays text" do
    record_events
    connection = connect_github(sending("Pushed by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Pushed").click
    execute_script <<~JS
      const text = document.activeElement
      text.replaceChildren("Said @here")
      getSelection().collapse(text, 1)
      text.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromPaste" }))
    JS
    all(".flow-gap").last.click
    send_keys " @channel"
    find("h1").click
    assert_selector ".flow-token", exact_text: "@channel"

    all(".flow-gap").last.click
    send_keys " @here"
    leave_open "é"
    assert_selector ".flow-token", count: 1, wait: 0
    click_on "Save"
    assert_text "Updated github to deploys."
    assert_equal [ "Said @here", nil, " ", "channel", " ", "here", "é" ], connection.reload.transform.dig("steps", 0, "fields", "text").map { it["text"] || it["token"] }
  end

  test "a key that comes while a letter of an input method is open does its work once" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    send_keys :end
    leave_open "é"
    press_over "é", "Enter", :enter
    assert_equal [ "Push by é\n" ], message_texts
    leave_open "é"
    press_over "é", "a", [ command_key, "a" ], code: "KeyA", modifiers: command_key == :command ? 4 : 2
    assert_selector ".flow-text[data-all]"
    assert_selector ".flow-send .flow-pill", count: 1
    assert_equal [ "Push by é\né" ], message_texts
    # The method keeps the Backspace that takes away its own letter.
    leave_open "é"
    assert_equal [ "é" ], message_texts
    send_keys [ command_key, "z" ]
    all(".flow-gap").last.click
    press "Backspace", keyCode: 229
    assert_selector ".flow-send .flow-pill", count: 1
  end

  test "a field goes to the place in the text where the user drops it" do
    record_events
    connection = connect_github(sending("Title", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Title").click
    send_keys :end, :enter, "aaaaaaaaaaaaaaaa", :enter, "end"
    find(".tree-key", exact_text: "action").drag_to find(".flow-gap", text: "Title")
    assert_selector ".flow-send .flow-pill", count: 2
    before, after = message_texts
    assert_match(/\ATitle\na{5,11}\z/, before)
    assert_match(/\Aa{5,11}\nend\z/, after)
  end

  test "a person writes a line for each item of a list, and shapes what stands in it" do
    commits = [ { id: "6dcb09b5b57875f3", message: "Round prices", author: { username: "mina" } }, { id: "a1b2c3d4e5f60718", message: "Sell out\n\nAn item can end.", author: {} } ]
    sources(:github).events.create!(headers: {}, body: { commits: }.to_json)
    connection = connect_github(sending("Pushed", { path: "body.commits" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-pill", text: "2 items").click
    find(".menu-item", text: "For each item, one line").click
    click_on "Add a field of each item"
    find(".menu-item[data-field=id]").click
    send_keys " by "
    click_on "Add a field of each item"
    find(".menu-item[data-field='author.username']").click
    assert_selector ".output-message-body", exact_text: "Pushed\n6dcb09b5b57875f3 by mina\na1b2c3d4e5f60718 by "

    select "comma", from: "joined by"
    { "6dcb09b5b57875f3" => [ "First 7 characters", "Characters", 4 ], "mina" => [ "If empty, use…", "Text if empty", "someone" ] }.each do |value, (format, setting, to)|
      find(".flow-pill", text: value).click
      find(".menu-item", text: format).click
      find("[aria-label='#{setting}']").set to
      send_keys :escape
    end
    assert_selector ".output-message-body", exact_text: "Pushed\n6dcb by mina, a1b2 by someone"
  end

  test "a person writes the first lines of a long list, as many as they want" do
    commits = [ "Round prices", "Sell out\n\nAn item can end.", *(3..12).map { "Commit #{it}" } ].map { { id: "6dcb09b5b57875f3", message: it } }
    sources(:github).events.create!(headers: {}, body: { commits: }.to_json)
    connection = connect_github(sending({ path: "body.commits" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-pill", text: "12 items").click
    find(".menu-item", text: "For each item, one line").click
    { "id" => false, "message" => true }.each do |field, lines|
      click_on "Add a field of each item"
      find(".menu-item[data-field=#{field}]").click
      all(".flow-each .flow-pill").last.click
      assert_selector ".menu-item", text: "UPPER CASE"
      assert_selector ".menu-item", text: "First line", count: lines ? 1 : 0
      lines ? find(".menu-item", text: "First line").click : click_on("Remove this pill")
      send_keys :escape
    end
    assert_selector ".output-message-body", exact_text: [ "Round prices", "Sell out", *(3..10).map { "Commit #{it}" }, "…and 2 more" ].join("\n")

    fill_in "at most", with: "2"
    assert_selector ".output-message-body", exact_text: "Round prices\nSell out\n…and 10 more"
    fill_in "at most", with: "0"
    assert_selector ".flow-send .field-error", text: "takes a whole number from 1"
    find_field("at most").send_keys :backspace
    assert_selector ".output-message-body", exact_text: [ "Round prices", "Sell out", *(3..12).map { "Commit #{it}" } ].join("\n")
  end

  test "an endpoint gets every item of a list, until a person says how many" do
    sources(:github).events.create!(headers: {}, body: { items: (1..11).to_a }.to_json)
    connection = Connection.create!(source: sources(:github), destination: forward(url: "https://api.example.com/hooks"),
      transform: { mode: "visual", steps: [ { id: "s1", type: "send", fields: { body: [ { t: "value", value: { path: "body.items", fns: [] } } ] } } ] })
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-pill", text: "11 items").click
    find(".menu-item", text: "For each item, one line").click
    select "comma", from: "joined by"
    click_on "Add a field of each item"
    find(".menu-item", text: "the item itself").click
    assert_field "at most", with: ""
    assert_text (1..11).to_a.join(", ")
  end

  test "a person makes a field a link, and changes where it leads and what it says" do
    sender = { login: "mina", url: "https://api.example.com/users/mina", html_url: "https://example.com/mina" }
    sources(:github).events.create!(headers: {}, body: { sender: }.to_json)
    connection = connect_github(sending({ path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find(".flow-pill", text: "mina").click
    find(".menu-item", text: "Link to sender.html_url").click
    assert_selector ".output-message-body a[href='#{sender[:html_url]}']", exact_text: "mina"
    find("[aria-label=URL]").select "sender.url"
    assert_selector ".output-message-body a[href='#{sender[:url]}']", exact_text: "mina"
    assert_equal [ "sender.url", %w[ sender.html_url sender.url event.url ] ], find("[aria-label=URL]").then { |url| [ url.find("option:checked").text, url.all("option").map(&:text) ] }
    find("[aria-label='Link text']").set "the sender"
    assert_selector ".output-message-body a[href='#{sender[:url]}']", exact_text: "the sender"
  end

  test "a person builds a case and its message by dragging fields, and takes one away again" do
    route = { mode: "visual", steps: [ { id: "s1", type: "route", cases: [ { id: "c1", label: "", match: "all", rules: [], steps: [] } ], otherwise: [] } ] }
    connection = connect_github(route)
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("button[aria-label='Expand body.pusher']").click
    find(".tree-key", exact_text: "ref").drag_to find(".flow-case", text: "No rules yet")
    assert_selector ".output-status", text: "The Case 1 case took this event and has no Send"
    find("[aria-label='Case name']").set "Main"
    assert_selector ".output-status", text: "The Main case took this event and has no Send"

    within(".flow-branch:not(.flow-otherwise)") { click_on "Add a step here" }
    click_on "Send to Slack"
    find(".tree-key", exact_text: "ref").drag_to find(".flow-send .flow-text")
    all(".flow-send .flow-gap").last.send_keys " moved"
    find(".tree-key", exact_text: "name").drag_to find(".flow-send .flow-pill")
    assert_selector ".output-message-body", text: %r{\A(octocat|refs/heads/main){2} moved\z}
    find(".flow-send .flow-pill", text: "refs/heads/main").click
    click_on "Remove this pill"
    assert_selector ".output-message-body", exact_text: "octocat moved"
  end

  test "a new word goes on the line of the one that the user took away" do
    record_events
    connection = connect_github(sending("Push by ", { path: "body.sender.login" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find(".flow-gap", text: "Push by").click
    send_keys :home, *[ :right ] * 5, :enter, *[ :right ] * 3, *[ :backspace ] * 3, "from "
    assert_selector ".output-message-body", text: "from mina"
    assert_equal [ "Push \nfrom " ], message_texts
  end

  test "the editor offers no field under a key with a dot, which a flow cannot read" do
    Event.delete_all
    [ "1.2.3", "1.2.4" ].each_with_index do |version, i|
      sources(:github).events.create!(headers: {}, body: { "release.version" => version, "name" => "web#{i}", "build.info" => { "tag" => "v#{i}" } }.to_json)
    end
    connection = connect_github(sending("Released"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("button[aria-label='Expand body.build.info']").click
    assert_selector ".tree-key[draggable=true]", exact_text: "name"
    [ "release.version", "build.info", "tag" ].each { assert_no_selector ".tree-key[draggable=true]", exact_text: it }

    click_on "Add a field to the message"
    within ".editor-popover" do
      assert_selector ".editor-mono", exact_text: "name"
      [ "release.version", "build.info", "build.info.tag" ].each { assert_no_selector ".editor-mono", exact_text: it }
    end
    send_keys :escape

    click_on "Add a step here", match: :first
    click_on "Route"
    click_on "+ Case"
    within ".editor-popover" do
      assert_selector "option", exact_text: "name"
      [ "release.version", "build.info.tag" ].each { assert_no_selector "option", exact_text: it }
    end
  end

  test "the Input tree says that a flow cannot read the fields under a key with no name" do
    Event.delete_all
    sources(:github).events.create!(headers: {}, body: { "" => { "tag" => "v1" }, "name" => "web" }.to_json)
    connection = connect_github(sending("Released"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    find("button[aria-label='Expand body.']").click
    tag = find(".tree-key:not([draggable])", exact_text: "tag")
    assert_equal "A flow cannot read a key that has a dot or no name, or the fields under it", tag[:title]
  end

  test "the buttons that show the selected event another way keep the keyboard" do
    Event.delete_all
    before, newest = %w[ docs web ].map { |name| sources(:github).events.create!(headers: {}, body: { "repository" => { name: } }.to_json) }
    connection = connect_github(sending("Pushed"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)

    find_button("JSON").send_keys :enter
    assert_selector ".editor-json", text: '"name": "web"'
    assert_equal "JSON", page.active_element.text
    { before => "docs", newest => "web" }.each do |event, name|
      find("[data-event='#{event.id}']").click
      assert_selector ".editor-json", text: "\"name\": \"#{name}\""
    end
    find_button("Tree").send_keys :enter
    assert_selector ".tree-key", exact_text: "repository"
    assert_equal "Tree", page.active_element.text

    find("button[aria-label='Expand body.repository']").send_keys :enter
    assert_selector ".tree-key", exact_text: "name"
    assert_equal "Collapse body.repository", page.active_element["aria-label"]
  end

  test "a menu that stays open after a choice stays at what opened it" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    click_on "+ Case"
    find(".editor-popover [data-value]:not(:disabled)", match: :first).click
    assert_selector ".flow-case-name", count: 4
    assert_menu_at find_button("+ Case")
    send_keys :escape

    find(".flow-send .flow-pill", match: :first).click
    find(".editor-popover .menu-item", text: "UPPER CASE").click
    assert_selector ".editor-menu-applied"
    assert_menu_at find(".flow-send .flow-pill", match: :first)
  end

  test "the keyboard keeps its place in a menu after a choice that keeps the menu open" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    find_button("+ Case").send_keys(:enter)
    find(".editor-popover select").select "action"
    assert_equal "Field", page.active_element["aria-label"]

    first, second = all(".editor-popover [data-value]:not(:disabled)").first(2).map { it["data-value"] }
    find(".editor-popover [data-value='#{first}']").send_keys(:enter)
    assert_selector ".flow-case-name", count: 4
    assert_equal second, page.active_element["data-value"]
    send_keys :enter
    assert_selector ".flow-case-name", count: 5
    assert_selector ".output-status", text: "Send" # or it says that two steps have one id
    send_keys :escape

    find(".flow-send .flow-pill", match: :first).send_keys(:enter)
    find(".editor-popover .menu-item", text: "UPPER CASE").send_keys(:enter)
    assert_selector ".editor-menu-applied"
    assert_match(/\Alower case/, page.active_element.text)
  end

  test "the flow stays where the user scrolled after each choice, and shows what the user adds" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)
    cdp "Emulation.setDeviceMetricsOverride", width: 1280, height: 800, deviceScaleFactor: 1, mobile: false

    visit edit_connection_path(connection)
    assert_events
    find(".flow-case-name[placeholder='Case 1']").ancestor(".flow-branch").find(".flow-gap", match: :first).click
    keep_scrolled do
      all(".flow-pill").last.click
      find(".editor-popover .menu-item", text: "First 7 characters").click
      assert_selector ".editor-menu-applied"
      assert_in_view all(".flow-pill").last
      assert_menu_at all(".flow-pill").last
    end
    send_keys :escape
    assert_equal "Message text", page.active_element["aria-label"]

    keep_scrolled 100 do
      all("select[aria-label=Check]").last.select "is false"
      assert_equal "is false", all("select[aria-label=Check]").last.value
    end
    keep_scrolled 100 do
      count = all(".flow-rule").size
      all("button[aria-label='Delete this rule']").last.click
      assert_selector ".flow-rule", count: count - 1
    end

    add = find("[data-step=c3] + .flow-branch-steps button[aria-label='Add a step here']")
    execute_script "arguments[0].scrollIntoView({ block: 'end' })", add
    add.click
    click_on "Only continue if"
    assert_in_view find("[data-step=c3] + .flow-branch-steps .flow-filter")

    scroll_flow 0
    find(".tree-key", exact_text: "action").drag_to find(".flow-route")
    assert_in_view find(".flow-case-name[placeholder='Case 4']").ancestor(".flow-case")
    scroll_flow 0
    click_on "+ Case"
    find(".editor-popover [data-value]:not(:disabled)", match: :first).click
    assert_selector ".flow-case-name", count: 5
    assert_menu_at find_button("+ Case")
    assert_in_view find_button("+ Case")
    click_on "Empty case: write its rules"
    assert_in_view find("[placeholder='Case 6']").ancestor(".flow-case")
    8.times do |added|
      within(find("[placeholder='Case 6']").ancestor(".flow-case")) { click_on "+ Rule" }
      all(".editor-popover .menu-item", minimum: 8)[added].click
      assert_selector ".flow-branch:nth-of-type(6) .flow-rule", count: added + 1
    end
    assert_in_view all(".flow-branch:nth-of-type(6) .flow-rule").last
  end

  test "the flow stays where the user scrolled when the events arrive, and when the pills show their fields" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)
    cdp "Emulation.setDeviceMetricsOverride", width: 1280, height: 600, deviceScaleFactor: 1, mobile: false

    with_events_held do
      visit edit_connection_path(connection)
      assert_text "Loading the recent events…"
      keep_scrolled 100 do
        execute_script "window.release()"
        assert_events
      end
    end
    keep_scrolled 100 do
      click_on "Fields"
      assert_selector ".flow-send .flow-pill-name"
    end
  end

  test "the flow stays where the user scrolled when the browser scrolls it up in the middle of a change" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)
    cdp "Emulation.setDeviceMetricsOverride", width: 1280, height: 800, deviceScaleFactor: 1, mobile: false

    visit edit_connection_path(connection)
    assert_events
    # WebKit does so when it lays the flow out while a part of it is missing.
    execute_script <<~JS
      const { outputPane } = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector("[data-controller~=transform-editor]"), "transform-editor")
      const render = outputPane.render
      outputPane.render = () => {
        document.querySelector(".flow").scrollTop -= 40
        render.call(outputPane)
      }
    JS
    keep_scrolled do
      all(".flow-gap").last.send_keys "Hi"
      assert_selector ".flow-gap", text: "Hi"
    end
    keep_scrolled do
      older = all(".editor-event[data-event]", minimum: 2)[1]
      older.click
      assert older.matches_selector?("[aria-current=true]")
    end
    keep_scrolled do
      all(".flow-pill").last.click
      find(".editor-popover .menu-item", text: "First 7 characters").click
      assert_selector ".editor-menu-applied"
    end
  end

  test "the keyboard keeps its place in the flow after each choice" do
    record_events
    connection = connect_github(JSON.parse(file_fixture("flows/t2.json").read))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_events
    all(".flow-pill").last.send_keys :enter
    find(".editor-popover .menu-item", text: "First 7 characters").send_keys :enter
    assert_selector ".editor-menu-applied"
    send_keys :escape
    assert_no_selector ".editor-popover"
    assert_equal all(".flow-pill").last, page.active_element

    find("button[aria-label='Add a step here']", match: :first).send_keys :enter
    find(".menu-item", text: "Only continue if").send_keys :enter
    assert_selector ".flow-filter"
    assert_equal find("button[aria-label='Add a step here']", match: :first), page.active_element
    send_keys :tab
    assert_equal find(".flow-filter button", text: "+ Rule"), page.active_element

    %w[ x-github-event x-github-delivery ].each_with_index do |field, added|
      send_keys :enter
      fill_in "Search fields", with: field
      find(".menu-item", text: field).send_keys :enter
      assert_selector ".flow-filter .flow-rule", count: added + 1
      assert_equal find(".flow-filter button", text: "+ Rule"), page.active_element
    end
    find(".flow-filter .flow-rule:last-child select").select "is empty"
    assert_no_selector ".flow-filter .flow-rule:last-child [aria-label=Value]"
    assert_equal find(".flow-filter .flow-rule:last-child select"), page.active_element
    find(".flow-filter .flow-rule:first-child button[aria-label='Delete this rule']").send_keys :enter
    assert_selector ".flow-filter .flow-rule", count: 1
    assert_equal find(".flow-filter .flow-rule .flow-pill"), page.active_element
    find(".flow-filter button[aria-label='Delete this step']").send_keys :enter
    assert_no_selector ".flow-filter"
    assert_equal find("button[aria-label='Add a step here']", match: :first), page.active_element

    find_button("+ Case").send_keys :enter
    find(".editor-popover [data-value]:not(:disabled)", match: :first).send_keys :enter
    assert_selector ".flow-case-name", count: 4
    send_keys :escape
    assert_no_selector ".editor-popover"
    assert_equal find_button("+ Case"), page.active_element
    send_keys :enter
    find(".menu-item", text: "Empty case: write its rules").send_keys :enter
    assert_equal find("[placeholder='Case 5']").ancestor(".flow-case").find("button", text: "+ Rule"), page.active_element

    names = all("[aria-label='Case name']", count: 5).map(&:value)
    all("button[aria-label='Delete this case']")[1].send_keys :enter
    assert_equal names.values_at(0, 2, 3, 4), all("[aria-label='Case name']", count: 4).map(&:value)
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

  test "a webhook value shaped like the editor's markup stays text, and the editor sends what the server sends" do
    Event.delete_all
    events = [ "\u0001editor:<!channel>\u0002", "\u0001editor:\u0002" ].map { sources(:github).events.create!(headers: {}, body: { text: it }.to_json) }
    connection = connect_github(sending({ path: "body.text" }))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    events.each do |event|
      find(".editor-event", text: "##{event.id}").click
      assert_selector ".output-status", text: "Send · Webhook ##{event.id}"
      assert_no_selector ".output-mention, .output-message-body a"
      assert_no_selector ".flow-pill", text: "@channel"
    end
    assert_equal results_on_server(connection), results_in_editor
  end

  test "a create whose destination went meanwhile keeps the flow the user built, and goes nowhere until they choose another" do
    record_events
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/services/alerts")
    sign_in_as users(:one)

    visit new_connection_path
    select "github", from: "Source"
    assert_events
    click_on "Add a step here", match: :first
    click_on "Only continue if"
    select "alerts", from: "Destination"
    Destination.find_by!(name: "alerts").destroy!
    click_on "Create connection"

    assert_text "alerts was deleted. Choose another destination."
    assert_select "Destination", selected: "Choose a destination"
    assert_events
    assert_text "Choose a destination, and this shows what it gets."
    assert_button "Send test", disabled: true
    click_on "Create connection"
    assert_selector ".field-error", text: "Choose a destination."
    assert_empty Connection.all, "a second press sent the messages to a place that nobody chose"

    select "deploys", from: "Destination"
    assert_no_selector ".field-error"
    assert_selector ".output-message-body", text: "pull_request by mina"
    click_on "Create connection"
    assert_text "github is connected to deploys"
    assert_equal %w[ filter send ], Connection.sole.transform["steps"].pluck("type")
  end

  test "a transform far over its limit gets the words of the server, and stays in the editor" do
    record_events
    sign_in_as users(:one)

    visit new_connection_path
    select "github", from: "Source"
    assert_events
    click_on "JavaScript"
    code = "return null // #{"a" * 600.kilobytes}"
    execute_script "arguments[0].value = arguments[1]; arguments[0].dispatchEvent(new Event('input', { bubbles: true }))", find_field("JavaScript"), code
    assert_text "The transform is larger than 64 KB."

    click_on "Send test"
    assert_selector "[data-test=error]", text: "The transform is larger than 64 KB."
    click_on "Create connection"
    assert_selector "#connection_transform_error[role=alert]", text: /postie cannot save this flow.*The transform is larger than 64 KB\./m
    assert_equal code, find_field("JavaScript").value
    assert_empty Connection.all

    execute_script "arguments[0].value = arguments[1]; arguments[0].dispatchEvent(new Event('input', { bubbles: true }))", find_field("JavaScript"), "return null"
    assert_no_selector "#connection_transform_error"
  end

  test "the editor loads the events of a source after another failed to load" do
    record_events
    sign_in_as users(:one)

    visit new_connection_path
    assert_events
    select "shop", from: "Source"
    assert_text "No events yet"
    sources(:shop).destroy!
    assert_text "postie could not load the recent events", wait: CATCH_UP
    select "github", from: "Source"
    assert_events
    select "shop", from: "Source"
    within "#editor-input" do
      assert_text "postie could not load the recent events"
      assert_no_text "Webhook URL"
      assert_no_selector "code"
    end
    within("#editor-output") { assert_text "postie could not load the recent events" }
    select "github", from: "Source"

    assert_events
    assert_selector ".output-status", text: "Send · pull_request"
    assert_no_text "postie could not load the recent events"
  end

  test "a person tries the flow on an event that is older than those that Input starts with" do
    oldest, * = Array.new(5) { sources(:github).receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}")) }
    connection = connect_github(sending("Pushed"))
    sign_in_as users(:one)

    stub_const(Source::Examples, :RECENT, 1) do
      visit edit_connection_path(connection)
      assert_selector ".editor-event[data-event]", count: 4
      click_on "Show older"
      assert_selector ".editor-event[data-event]", count: 6
      find(".editor-event[data-event='#{oldest.id}']").click
      assert_selector ".output-status", text: "Send · push ##{oldest.id}"
      assert_no_button "Show older"
    end
  end

  test "the list of events shows the time of the viewer, with the date of an earlier day and the year of an earlier one, and breaks no name" do
    zone = "America/Los_Angeles"
    midnight = Time.current.in_time_zone(zone).beginning_of_day
    last_year, earlier, today = [ midnight.beginning_of_year - 1.day, midnight - 3.days, midnight + 1.minute ].map do |time|
      sources(:shop).receive(Webhook.new(body: { monitor: "billing", status: "down" }.to_json)).tap { it.update_columns(created_at: time) }
    end
    browser_in zone
    emulate(scheme: "light", width: 1280, touch: false)
    sign_in_as users(:one)

    visit new_connection_path(event_id: today.id)
    select "shop", from: "Source"
    [ today, earlier, last_year ].each do |event|
      time = event.created_at.in_time_zone(zone)
      date = "%b %-d#{", %Y" if time.year != midnight.year} " if event != today
      row = find("[data-event='#{event.id}']")
      assert_equal "billing · down ##{event.id} #{time.strftime("#{date}%H:%M")}", row.text.squish
      assert_equal 20, evaluate_script("arguments[0].offsetHeight", row.find(".editor-event-name")), "the name is on several lines"
    end
    assert_equal earlier.created_at.in_time_zone(zone).strftime("%A, %B %-d, %Y at %-I:%M:%S %p %Z"), find(".editor-event-meta", text: "##{earlier.id}")[:title]
  end

  test "a source without events shows its webhook URL and the starter, and then its first event by itself, which leaves what a person writes as it is" do
    sign_in_as users(:one)

    visit new_connection_path
    select "shop", from: "Source"
    assert_text "No events yet"
    assert_selector "figcaption", text: "Webhook URL"
    assert_selector "code", text: "/hooks/#{sources(:shop).token}"
    click_on "Fields"
    assert_selector ".flow-pill", text: "source.name"
    assert_text "When shop receives an event"

    receive_payment
    assert_events wait: CATCH_UP
    assert_equal "Fields", page.active_element.text
    click_on "Values"
    assert_selector ".output-message-body", exact_text: "Stripe invoice.paid · evt_1"

    empty_shop = -> { Event.delete_all; refresh; select "shop", from: "Source"; assert_text "No events yet" }
    empty_shop.call
    click_on "Copy"
    # postie does not answer at first, as while it restarts.
    execute_script "const ask = fetch; window.fetch = async () => { window.fetch = ask; return new Response(null, { status: 503 }) }"
    receive_payment
    assert_events wait: CATCH_UP
    assert_equal find(".editor-event[aria-current=true]", match: :first), page.active_element

    empty_shop.call
    text = all(".flow-gap").last
    text.send_keys "ab", :left
    receive_payment
    assert_events wait: CATCH_UP
    text.send_keys "!"
    assert_equal text, page.active_element
    assert_selector ".output-message-body", text: /a!b\z/
  end

  test "the first message is about its event, however early the person creates the connection" do
    Event.delete_all
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    receive_payment
    sign_in_as users(:one)

    with_events_held do
      visit root_path
      click_on "deploys"
      assert_text "Loading the recent events…"
      click_on "Create connection"
    end
    click_on "Send it now"
    assert_selector "h1", text: "The first message is on its way"
    2.times { perform_enqueued_jobs }

    assert_equal [ "Stripe invoice.paid · evt_1" ], texts_sent_to(slack)
  end

  test "the first message fits what the person picks while the recent events load" do
    Destination::Telegram.create!(name: "ops", bot_token: "1:#{"a" * 35}", chat_id: "-1")
    payment, push = receive_payment, events(:push)
    sign_in_as users(:one)

    { { "Destination" => "ops" } => [ payment, "Stripe invoice.paid · evt_1" ], { "Source" => "github" } => [ push, "New event from *github*: <#{push.url}|View>" ],
      { "Source" => "github", "Destination" => "ops" } => [ push, "New event from <b>github</b>: <a href=\"#{push.url}\">View</a>" ] }.each do |picks, (event, text)|
      with_events_held do
        visit new_connection_path(source_id: sources(:shop), destination_id: destinations(:deploys))
        assert_text "Loading the recent events…"
        picks.each { |field, name| select name, from: field }
        click_on "Create connection"
        assert_text "is connected to"
      end

      connection = Connection.last
      Transform.run(connection.transform, event.envelope, connection.destination.kind) => Transform::Sent(payload:)
      assert_equal [ event.source.name, text ], [ connection.source.name, payload["text"] ]
    end
  end

  test "the first message is one that the chosen kind of destination takes" do
    forward(url: "https://api.example.com/hooks")
    sign_in_as users(:one)

    visit new_connection_path(source_id: sources(:github), destination_id: destinations(:deploys))
    assert_selector ".output-message-body", text: "push"
    select "billing", from: "Destination"
    assert_selector ".output-body", text: '"name": "octocat"'
    assert_equal events(:push).payload, JSON.parse(find(".output-body").text)
  end

  test "the first message keeps what the person types while the recent events load" do
    receive_payment
    sign_in_as users(:one)

    with_events_held do
      visit new_connection_path(source_id: sources(:shop))
      assert_text "Loading the recent events…"
      all(".flow-gap").last.send_keys("!", :left)
      execute_script "window.release()"
      assert_selector ".output-message-body", exact_text: "Stripe invoice.paid · evt_1!"
      send_keys "?"
      assert_selector ".output-message-body", exact_text: "Stripe invoice.paid · evt_1?!"
    end
  end

  test "the first message follows the source until the person changes it, and stays when the recent events do not load" do
    receive_payment
    sign_in_as users(:one)

    with_events_held do
      visit new_connection_path(source_id: sources(:shop))
      assert_text "Loading the recent events…"
      execute_script "window.release(Promise.reject())"
      assert_text "postie could not load the recent events"
      assert_selector ".flow-pill", text: "type"
    end

    visit new_connection_path(source_id: sources(:shop))
    assert_selector ".output-message-body", exact_text: "Stripe invoice.paid · evt_1"
    select "github", from: "Source"
    assert_selector ".output-message-body", text: /\Apush by/
    all(".flow-gap").last.send_keys("!")
    select "shop", from: "Source"
    assert_selector ".output-status", text: "Send · invoice.paid"
    assert_selector ".output-message-body", text: /\A\s*by\s+in !\z/
  end

  test "a phone shows one pane at a time" do
    record_events
    emulate(scheme: "light", width: 390, touch: true)
    sign_in_as users(:one)

    visit new_connection_path
    assert_selector ".editor-event[aria-current=true]"
    assert_selector ".page-header", text: "github to deploys"
    cut = evaluate_script(<<~JS)
      (({ bottom }) => [ ...document.querySelectorAll(".editor-events .editor-event") ].map((row) => row.getBoundingClientRect())
        .filter((row) => row.top < bottom && row.bottom > bottom).map((row) => (bottom - row.top) / row.height))(document.querySelector(".editor-events").getBoundingClientRect())
    JS
    assert_in_delta 0.5, cut.sole, 0.1, "the list does not show that it goes on"
    assert_no_selector ".flow-node"
    click_on "Transform"
    assert_selector ".flow-node", text: "On webhook"
    assert_no_selector ".editor-event"
    click_on "Output"
    assert_selector ".output-status", text: "Send · pull_request"
    assert_no_selector ".flow-node"
    click_on "Input"
    find(".editor-event", text: "push").click
    click_on "Output"
    assert_selector ".output-status", text: "Send · push"
    click_on "Input"
    select "shop", from: "Source"
    assert_selector ".page-header", text: "shop to deploys"
    emulate(scheme: "light", width: 820, touch: true) # an upright tablet
    assert_selector ".page-header", text: "shop to deploys"
  end

  test "a phone shows the result of a test, wherever the user is" do
    record_events
    destinations(:deploys).update!(webhook_url: "#{start_slack.url}/services/deploys")
    emulate(scheme: "light", width: 390, touch: true)
    sign_in_as users(:one)

    visit new_connection_path
    assert_events
    click_on "Send test"
    result = find("[data-test=send]", text: "Test delivered")
    assert_selector "[role=tab][aria-selected=true]", text: "Output"
    assert evaluate_script("(box => box.top >= 0 && box.bottom <= innerHeight)(arguments[0].getBoundingClientRect())", result), "the result is out of view"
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
    texts = ".flow :is(input, select, [contenteditable]), .editor-popover input"
    assert_equal [ "16px" ], evaluate_script("[ ...new Set([ ...document.querySelectorAll(arguments[0]) ].map((text) => getComputedStyle(text).fontSize)) ]", texts)
    send_keys :escape
    click_on "JavaScript"
    assert_equal "16px", find_field("JavaScript").style("font-size")["font-size"]

    click_on "Visual"
    find(".flow-rule [aria-label=Value]", match: :first).set("refs/heads/a-branch-with-a-name-that-is-longer-than-the-line")
    overlaps = <<~JS
      ((value, event) => value.right > event.left && value.bottom > event.top)(...[ ...document.querySelectorAll(".flow-rule:first-child :is(.flow-right, .flow-left-box)") ].map((part) => part.getBoundingClientRect()))
    JS
    { 844 => "above", 880 => "beside" }.each do |width, place|
      cdp "Emulation.setDeviceMetricsOverride", width:, height: 390, deviceScaleFactor: 1, mobile: true
      assert_not evaluate_script(overlaps), "the value covers what the event has, #{place} it at #{width}px"
    end
  end

  test "the keyboard moves between the panes of a narrow screen as tabs" do
    record_events
    emulate(scheme: "light", width: 800, touch: false)
    sign_in_as users(:one)

    visit new_connection_path
    assert_events
    find("[role=tab]", text: "Transform").click
    page.active_element.send_keys(:right)
    assert_equal "Output", page.active_element.text
    assert_selector "[role=tab][aria-selected=true]", text: "Output"
    assert_selector ".output-status", text: "Send · pull_request"
    send_keys :right
    assert_equal "Input", page.active_element.text
    send_keys :end
    assert_equal "Output", page.active_element.text
    send_keys :home
    assert_equal "Input", page.active_element.text
    send_keys :left
    assert_equal "Output", page.active_element.text
    assert_selector ".output-status"

    send_keys :tab
    assert_not_equal "tab", page.active_element[:role]
  end

  test "Back after Create connection leads to the connection that a person made, whichever ends they picked" do
    connect_github sending("Paid")
    sources(:github).events.create!(body: "{}", headers: {}).deliveries.sole.update!(status: :delivered, delivered_at: Time.current)
    Destination::Slack.create!(name: "billing", webhook_url: "http://127.0.0.1:9/a")
    receive_payment
    sign_in_as users(:one)

    { connections_path => "New connection", root_path => "Send it somewhere" }.each do |page, button|
      visit page
      click_on button
      select "shop", from: "Source"
      select "deploys", from: "Destination"
      find("[aria-label='Message text']", match: :first).send_keys "Mine"
      find_button("Create connection").double_click
      assert_text "Created shop to deploys."

      go_back
      assert_selector "h1", text: "shop to deploys"
      assert_selector "[aria-label='Message text']", text: "Mine"
      sources(:shop).connections.sole.destroy!
    end
  end

  test "Back to a new connection that postie refused shows what the person wrote, also when an older one joins the same two" do
    connect_github sending("Paid")
    sign_in_as users(:one)
    visit new_connection_path
    select "github", from: "Source"
    click_on "JavaScript"
    fill_in "JavaScript", with: "return {"
    click_on "Create connection"
    assert_selector "[role=alert]", text: "postie cannot save this flow"

    click_on "Destinations"
    assert_selector "h1", text: "Destinations"
    go_back
    assert_selector "h1", text: "New connection"
    assert_field "JavaScript", with: "return {"
  end

  test "a person who goes Back before the answer to Create connection finds the list, and Forward leads to the connection that was made" do
    connect_github sending("Paid")
    sign_in_as users(:one)
    visit connections_path
    click_on "New connection"
    select "shop", from: "Source"
    cdp "Network.enable"
    cdp "Network.emulateNetworkConditions", offline: false, latency: 1500, downloadThroughput: -1, uploadThroughput: -1
    click_on "Create connection"
    # On Linux, Puma does not run a request whose sender left before a thread took it.
    Timeout.timeout(CATCH_UP) { sleep 0.05 until sources(:shop).connections.exists? }
    go_back
    assert_selector "h1", text: "Connections"
    cdp "Network.disable"
    assert_selector ".list-title", text: "shop to deploys", wait: CATCH_UP

    page.refresh
    assert_selector "h1", text: "Connections"
    go_forward
    assert_selector "h1", text: "shop to deploys"
    assert_equal 1, sources(:shop).connections.count
  end

  test "Back leads to the message that a person did not save, and a link to the saved one, also on a slow postie" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    find(".flow-gap").send_keys(" not yet")
    assert_selector ".output-message-body", text: "Saved not yet"

    click_on "Connections"
    assert_selector "h1", text: "Connections"
    go_back
    assert_selector ".output-message-body", text: "Saved not yet"

    click_on "Connections"
    assert_selector "h1", text: "Connections"
    cdp "Network.enable"
    cdp "Network.emulateNetworkConditions", offline: false, latency: 2000, downloadThroughput: -1, uploadThroughput: -1
    click_on "github to deploys"
    assert_selector ".output-message-body", exact_text: "Saved", wait: CATCH_UP
  ensure
    cdp "Network.disable"
  end

  test "a person who presses Save twice saves once, and finds their message after Back, a reload and Forward" do
    record_events
    connection = connect_github(sending("Saved"))
    sign_in_as users(:one)
    click_on "Connections"
    assert_selector "h1", text: "Connections" # The wire has a link of the same name.
    click_on "github to deploys"
    change_message
    find_button("Save").double_click
    assert_text "Updated github to deploys."
    assert_equal [ sending("Saved not yet"), sending("Saved") ], connection.reload.versions.map(&:transform)

    go_back
    assert_selector ".output-message-body", exact_text: "Saved not yet"
    assert_no_text "Updated github to deploys."
    refresh
    assert_selector ".output-message-body", exact_text: "Saved not yet"
    go_back
    assert_selector "h1", text: "Connections"
    go_forward
    assert_selector ".output-message-body", exact_text: "Saved not yet"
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
    assert_selector ".going", text: "shop to deploys is deleted in"
  end

  private
    def record_events
      Event.delete_all
      EVENTS.each do |event|
        headers, body = event["headers"], event["body"].to_json
        sources(:github).events.create!(headers:, body:, topic: Source::Kind.find("github").topic(Webhook.new(headers:, body:)), created_at: event["event"]["received_at"])
      end
    end

    # The events are here, and one of them is selected.
    def assert_events(**)
      assert_selector ".editor-event[aria-current=true]", visible: :all, **
    end

    # What the flow does with these kinds of event, as Input marks them.
    def assert_marks(marks)
      marks.each { |topic, does| assert_selector ".editor-event[aria-expanded]:has([aria-label=#{does}]):not(:has([aria-label]:not([aria-label=#{does}])))", exact_text: topic }
    end

    def design_failures(css = "")
      execute_script "const sheet = new CSSStyleSheet(); sheet.replaceSync(arguments[0]); document.adoptedStyleSheets = [ sheet ]", css
      rendered_audit["failures"]
    end

    def receive_payment
      sources(:shop).receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))
    end

    def change_message
      find(".flow-gap", text: "Saved").send_keys " not yet"
      assert_selector ".output-message-body", exact_text: "Saved not yet"
    end

    # The page gets its events once the test calls window.release.
    def with_events_held
      held = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
        const ask = window.fetch
        window.fetch = async (url, options) => {
          if (/\\/events(\\?event_id|$)/.test(url)) await new Promise((release) => { window.release = release })
          return ask(url, options)
        }
      JS
      yield
    ensure
      page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: held["identifier"])
    end

    def newest(topic = nil)
      sources(:github).events.where({ topic: }.compact).newest_first.first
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

    def command_key
      evaluate_script("navigator.platform").start_with?("Mac") ? :command : :control
    end

    def press(key, code = key, keyCode: 0, **)
      %w[ rawKeyDown keyUp ].each { cdp("Input.dispatchKeyEvent", type: it, key:, code:, windowsVirtualKeyCode: keyCode, **) }
    end

    # Types a letter that the input method can still change.
    def leave_open(letter)
      cdp "Input.imeSetComposition", text: letter, selectionStart: letter.size, selectionEnd: letter.size
    end

    # Chrome on a Mac sends a key twice then: for the input method, which writes its letter, and for the page.
    def press_over(letter, key, keys, code: key, **)
      cdp("Input.dispatchKeyEvent", type: "rawKeyDown", key:, code:, windowsVirtualKeyCode: 229, **)
      cdp "Input.insertText", text: letter
      cdp("Input.dispatchKeyEvent", type: "keyUp", key:, code:, **)
      send_keys keys
    end

    def background_of(selector)
      evaluate_script("getComputedStyle(document.querySelector(arguments[0])).backgroundColor", selector)
    end

    # The texts of the message, without its fields, as Save sends them.
    def message_texts
      JSON.parse(find("#connection_transform", visible: :all).value).dig("steps", 0, "fields", "text").filter_map { it["text"] }
    end

    # A message can have no fields, so this does not wait for one.
    def message_pills = all(".flow-send .flow-pill", wait: 0)

    def scroll_flow(to)
      execute_script "document.querySelector('.flow').scrollTop = arguments[0]", to
      evaluate_script("document.querySelector('.flow').scrollTop")
    end

    # At the end of the flow, or a little above it for a change that makes the flow shorter.
    def keep_scrolled(above = 0)
      scrolled = scroll_flow(scroll_flow(9999) - above)
      assert_operator scrolled, :>, 100

      yield
      assert_in_delta scrolled, evaluate_script("document.querySelector('.flow').scrollTop"), 1
    end

    def assert_in_view(element)
      assert evaluate_script(<<~JS, element), "the flow does not show it"
        ((box, flow) => box.top >= flow.top - 1 && box.bottom <= flow.bottom + 1)(arguments[0].getBoundingClientRect(), document.querySelector(".flow").getBoundingClientRect())
      JS
    end

    # The open menu sits right below or right above what opened it, and beside it.
    def assert_menu_at(opener)
      menu, at = [ find(".editor-popover"), opener ].map { evaluate_script("arguments[0].getBoundingClientRect().toJSON()", it) }
      assert_includes 0..8, [ menu["top"] - at["bottom"], at["top"] - menu["bottom"] ].max.round, "the menu is not above or below its opener"
      assert menu["left"] < at["right"] && at["left"] < menu["right"], "the menu is not beside its opener"
    end

    # [ id, status, payload ] for each recent event, as the editor shows it and as the server runs it.
    def results_in_editor
      evaluate_script(<<~JS)
        (() => {
          const editor = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector("[data-controller~=transform-editor]"), "transform-editor")
          return editor.state.events.map((input, i) => [ input.event.id, editor.state.results[i].status, editor.state.results[i].payload || null ])
        })()
      JS
    end

    def results_on_server(connection)
      connection.source.events.newest_first.map do |event|
        result = Transform.run(connection.transform, event.envelope, "slack")
        [ event.id, { Transform::Sent => "send", Transform::Skipped => "skip" }.fetch(result.class, "error"), result.try(:payload) ]
      end
    end

    def post_hook(event)
      Net::HTTP.post(URI("#{Capybara.current_session.server.base_url}/hooks/#{sources(:github).token}"), event.body, event.headers.merge("content-type" => "application/json"))
    end
end
