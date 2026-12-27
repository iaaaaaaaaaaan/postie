require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/delivery_test_helper"

# How each part behaves, on a page that has it.
class UiPartsTest < ApplicationSystemTestCase
  include DesignAudit, DeliveryTestHelper

  test "a menu closes on Escape, which gives the focus back, on a click outside it and when the focus leaves it" do
    visit_first_source
    summary = find("summary", text: "Send a sample")

    summary.click
    find_button("An Amazon SNS message").send_keys :escape
    assert_no_button "An Amazon SNS message"
    assert summary.evaluate_script("this === document.activeElement")

    summary.click
    assert_button "An Amazon SNS message"
    find("h1").click
    assert_no_button "An Amazon SNS message"

    summary.click
    all("details[open] .menu-item").last.send_keys :tab
    assert_no_button "An Amazon SNS message"
  end

  # Safari gives no focus to a button that is pressed, as Chrome gives none to the edge of the list.
  test "a menu stays open when a person presses something in it that takes no focus" do
    visit_first_source
    find("summary", text: "Send a sample").click
    list = find("details[open] .menu-panel")

    page.driver.browser.action.move_to_location(*list.evaluate_script("(({ x, y }) => [ x + 3, y + 3 ])(this.getBoundingClientRect())").map(&:round)).click.perform

    assert_button "An Amazon SNS message"
    find_button("An Amazon SNS message").send_keys :escape
    assert_no_button "An Amazon SNS message"
  end

  test "a dialog shows the focus to a person with a keyboard and not after a click, and gives it back on Escape" do
    visit_source
    # Safari does this itself.
    execute_script <<~JS
      const { showModal } = HTMLDialogElement.prototype
      HTMLDialogElement.prototype.showModal = function () {
        showModal.call(this)
        const focused = document.activeElement
        focused.blur()
        focused.focus({ focusVisible: true })
      }
    JS

    click_on "Delete"
    assert_selector "dialog [aria-label=Close]:focus"
    assert_no_selector "dialog :focus-visible"
    assert_no_selector "dialog .tooltip-text"
    click_on "Cancel"

    find_button("Delete").send_keys :enter
    assert_selector "dialog [aria-label=Close]:focus-visible"
    assert_selector "dialog .tooltip-text", text: "Close"

    find("dialog").send_keys :escape
    assert_no_selector "dialog"
    assert_selector "button:focus-visible", exact_text: "Delete"
  end

  test "Skip to content shows where it leads, the keyboard goes on from there, and a click on text there draws no ring" do
    visit_source
    page.refresh # After the sign-in, the keyboard would go on from the button that was pressed there.

    send_keys :tab, :enter
    assert_selector "#main:focus"
    assert_equal "solid", find("main").style("outline-style")["outline-style"]

    send_keys :tab
    assert_equal "none", find("main").style("outline-style")["outline-style"]
    assert_selector "main button:focus", exact_text: "Delete"

    # A click must not give the focus to all that it is in, or the next key draws a ring around that.
    find("h1").click
    send_keys :shift
    assert_no_selector ":focus-visible"
  end

  # While Figtree loads, Safari hides a password behind a dot that Figtree lacks.
  test "Safari gets a password in the font that it needs" do
    visit new_session_path

    assert_no_match "system-ui", find_field("Password").style("font-family")["font-family"]
  end

  test "a button shows its tooltip on focus until Escape, also after an earlier Escape" do
    connection = connect(sources(:github))
    sign_in_as users(:one)
    visit edit_connection_path(connection)
    assert_selector ".flow-node" # by a script

    find_button("Delete").send_keys :escape, :tab
    assert_selector "#pause-hint", wait: 0 # The page reads itself again, and would show it then in any case.

    find_button("Pause").send_keys :escape
    assert_no_selector "#pause-hint"
  end

  test "Copy copies the code and says so for a moment" do
    visit_event
    execute_script "window.later = []; window.setTimeout = (run, wait) => wait <= 5000 && later.push(run)"

    assert_copies_payload do
      assert_text "Copied"
      execute_script "later.forEach(run => run())"
      assert_no_text "Copied"
    end
  end

  test "Copy copies the code without HTTPS" do
    visit_event
    execute_script 'Object.defineProperty(navigator, "clipboard", { value: undefined })'

    assert_copies_payload { assert_text "Copied" }
  end

  test "after Back, a row is still open and closes again, and its code block no longer says that it copied" do
    visit_refused_requests
    find(".disclosure > summary").click
    within ".disclosure-body" do
      click_on "Copy"
      assert_text "Copied"
    end

    click_on "Sources"
    assert_selector "h1", exact_text: "Sources"
    go_back
    assert_selector ".disclosure[open]"
    assert_no_text "Copied"

    find(".disclosure > summary").click
    assert_no_selector ".disclosure[open]"
  end

  test "the navigation, the details of a row and a code block are readable without JavaScript" do
    visit_refused_requests
    emulate(scheme: "light", width: 320, touch: false, javascript: false)
    page.refresh

    assert_link "Targets"
    find(".disclosure > summary").click
    click_on "Open refused request"
    assert_text '"pusher": "octocat"'
    assert_no_button "Copy"
  end

  private
    # Only a first source does not know its sender yet, and has the menu.
    def visit_first_source
      Source.delete_all
      sign_in_as users(:one)
      visit source_path(Source.create!(name: "billing"))
    end

    def visit_source
      sign_in_as users(:one)
      visit source_path(sources(:shop))
    end

    def visit_event
      event = sources(:github).events.create!(body: '{"pusher":"octocat"}', headers: {})
      sign_in_as users(:one)
      visit event_path(event)
    end

    def visit_refused_requests
      source = sources(:github)
      source.update!(signature_check: "github")
      source.receive(Webhook.new(body: '{"pusher":"octocat"}'))
      sign_in_as users(:one)
      visit source_refused_requests_path(source)
    end

    # The payload is what a person gets who pastes after this, and not what the clipboard had before.
    def assert_copies_payload
      assert_text "octocat"
      execute_script "document.body.append(Object.assign(document.createElement('textarea'), { value: 'Something else' })); document.body.lastChild.select()"
      edit "cut"
      click_on "Copy"
      yield
      execute_script "document.body.lastChild.focus()"
      edit "paste"

      assert_equal %({\n  "pusher": "octocat"\n}), evaluate_script("document.body.lastChild.value")
    end

    # As Ctrl+X and Ctrl+V do, which are other keys on a Mac.
    def edit(command)
      cdp "Input.dispatchKeyEvent", type: "keyDown", commands: [ command ]
    end
end
