require "application_system_test_case"
require "test_helpers/design_audit"

class ComponentsTest < ApplicationSystemTestCase
  include DesignAudit

  teardown { stop_emulating }

  %w[ /components /components/explorer ].product(%w[ light dark ], [ 320, 1440 ], [ false, true ]).each do |path, scheme, width, touch|
    label = "#{path} in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "#{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      visit path
      assert_emulated(scheme:, width:, touch:)

      assert_design label

      all("details.menu > summary", minimum: 1).each do |summary|
        summary.click
        assert_selector "details[open]", count: 1
        assert_design "#{label}, menu #{summary.text.inspect} open", within: "details[open]"
        summary.send_keys :escape
      end

      click_on "Export"
      assert_design "#{label}, dialog open", within: "dialog[open]"
      click_on "Cancel"

      expand_row
      assert_design "#{label}, row expanded"
    end
  end

  test "the browser loads the font of the app" do
    visit components_path

    assert_equal [ "loaded" ], evaluate_async_script(<<~JS)
      document.fonts.ready.then(fonts => arguments[0]([ ...fonts ].filter(font => font.family === "Figtree").map(font => font.status)))
    JS
  end

  test "a menu closes on Escape and gives the focus back" do
    visit components_explorer_path
    summary = find("summary", text: "All sources")

    summary.click
    find_link("github").send_keys :escape

    assert_no_link "github"
    assert summary.evaluate_script("this === document.activeElement")
  end

  test "a menu closes on a click outside it" do
    visit components_explorer_path
    find("summary", text: "All sources").click
    assert_link "github"

    find("h1").click

    assert_no_link "github"
  end

  test "a menu closes when the focus leaves it" do
    visit components_explorer_path
    find("summary", text: "All sources").click

    find_link("vercel").send_keys :tab

    assert_no_link "github"
  end

  # Safari gives no focus to a button that is pressed, as Chrome gives none to the edge of the list.
  test "a menu stays open when a person presses something in it that takes no focus" do
    visit components_explorer_path
    find("summary", text: "All sources").click
    list = find("details[open] .menu-panel")

    page.driver.browser.action.move_to_location(*list.evaluate_script("(({ x, y }) => [ x + 3, y + 3 ])(this.getBoundingClientRect())").map(&:round)).click.perform

    assert_link "github"
    find_link("github").send_keys :escape
    assert_no_link "github"
  end

  test "a dialog closes on Escape and gives the focus back" do
    visit components_explorer_path
    click_on "Export"
    within("dialog") { assert_text "Export events" }

    find("dialog").send_keys :escape

    assert_no_selector "dialog"
    assert find_button("Export").evaluate_script("this === document.activeElement")
  end

  test "a dialog shows the focus to a person with a keyboard, and not after a click" do
    visit components_explorer_path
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

    click_on "Export"
    assert_selector "dialog [aria-label=Close]:focus"
    assert_no_selector "dialog :focus-visible"
    assert_no_selector "dialog .tooltip-text"
    click_on "Cancel"

    find_button("Export").send_keys :enter
    assert_selector "dialog [aria-label=Close]:focus-visible"
    assert_selector "dialog .tooltip-text", text: "Close"

    find("dialog").send_keys :escape
    assert_no_selector "dialog"
    assert_selector "button:focus-visible", exact_text: "Export"
  end

  test "a click on text takes no focus, so no key draws a ring around the page" do
    visit components_explorer_path

    find("h1").click
    send_keys :shift

    assert_no_selector ":focus-visible"
  end

  test "Skip to content shows where it leads, and the keyboard goes on from there" do
    visit components_explorer_path

    send_keys :tab, :enter
    assert_selector "#main:focus"
    assert_equal "solid", find("main").style("outline-style")["outline-style"]

    send_keys :tab
    assert_equal "none", find("main").style("outline-style")["outline-style"]
    assert_selector "main a[aria-label=Refresh]:focus"
  end

  { [ 844, true ] => "16px", [ 844, false ] => "14px", [ 640, false ] => "16px" }.each do |(width, touch), size|
    test "a field has #{size} text at #{width}px#{" on a touchscreen" if touch}" do
      emulate(scheme: "light", width:, touch:)
      visit components_path

      assert_equal [ size ], evaluate_script("[ ...document.querySelectorAll('main :is(input:not([type=hidden]), select, textarea)') ].map(field => getComputedStyle(field).fontSize)").uniq
    end
  end

  test "a log row opens and closes its details" do
    visit components_explorer_path
    details = expand_row

    find(".log-toggle[aria-expanded=true]").click

    assert_no_selector details
  end

  test "an icon-only button shows its tooltip on focus until Escape" do
    visit components_explorer_path
    button = find("a[aria-label=Refresh]")

    find("#main").send_keys :tab
    assert_selector ".tooltip-text", text: "Refresh"

    button.send_keys :escape
    assert_no_selector ".tooltip-text"
  end

  test "Escape hides only a visible tooltip" do
    visit components_explorer_path
    main = find("#main")

    main.send_keys :escape
    main.send_keys :tab

    assert_selector ".tooltip-text", text: "Refresh"
  end

  test "a code block copies its code and says so for a moment" do
    visit components_explorer_path

    assert_copies_code do
      click_on "Copy"
      assert_text "Copied"
      assert_no_text "Copied", wait: 5
    end
  end

  test "a code block copies its code without HTTPS" do
    visit components_explorer_path
    execute_script 'Object.defineProperty(navigator, "clipboard", { value: undefined })'

    assert_copies_code do
      click_on "Copy"
      assert_text "Copied"
    end
  end

  test "after Back, a code block no longer says that it copied, and its row is still open" do
    visit components_explorer_path
    details = expand_row
    within details do
      click_on "Copy"
      assert_text "Copied"
    end

    leave_and_go_back

    assert_selector details
    assert_no_text "Copied"
  end

  test "the fields of a form have space between them" do
    visit components_path
    gaps = evaluate_script(<<~JS)
      [ ...document.querySelectorAll("form > .field + .field") ].map(field =>
        Math.round(field.getBoundingClientRect().top - field.previousElementSibling.getBoundingClientRect().bottom))
    JS

    assert_equal [ 16 ], gaps.uniq
  end

  test "a log row shows the whole of a button in its last cell" do
    visit components_explorer_path
    hidden = evaluate_script(<<~JS)
      (() => {
        const cell = document.querySelector(".log-row td:last-child")
        cell.innerHTML = '<button class="button button-secondary button-sm">Resend the event</button>'
        return cell.scrollWidth - cell.clientWidth
      })()
    JS

    assert_equal 0, hidden
  end

  test "a chart puts each label under its own bar" do
    visit components_path
    offsets = evaluate_script(<<~JS)
      (() => {
        const start = node => {
          const range = document.createRange()
          range.selectNodeContents(node)
          return range.getBoundingClientRect().left
        }
        const slots = [ ...document.querySelectorAll(".chart-slot") ]
        return [ ...document.querySelectorAll(".chart-x span") ].filter(label => label.textContent).map(label => {
          const slot = slots.find(slot => slot.querySelector("title").textContent.startsWith(`${label.textContent}: `))
          return [ label.textContent, Math.round(start(label) - slot.querySelector(".chart-hit").getBoundingClientRect().left) ]
        })
      })()
    JS

    assert_operator offsets.size, :>, 1
    assert_empty offsets.reject { |_, offset| offset.zero? }, "labels away from their bars, in px"
  end

  test "the navigation and the log details are readable without JavaScript" do
    emulate(scheme: "light", width: 320, touch: false, javascript: false)
    visit components_explorer_path

    assert_link "Targets"
    assert_text '"pusher": "octocat"'
    assert_no_button "Copy"
  end

  private
    def expand_row
      toggle = first(".log-toggle[aria-expanded=false]")
      toggle.click

      "##{toggle["aria-controls"]}".tap { |details| assert_selector details }
    end

    # The code of a row is what a person gets who pastes after this, and not what the clipboard had before.
    def assert_copies_code(&)
      row = expand_row
      execute_script "document.body.append(Object.assign(document.createElement('textarea'), { value: 'Something else' })); document.body.lastChild.select()"
      edit "cut"
      within(row, &)
      execute_script "document.body.lastChild.focus()"
      edit "paste"

      assert_equal <<~JSON.chomp, evaluate_script("document.body.lastChild.value")
        {
          "ref": "refs/heads/main",
          "commits": 3,
          "pusher": "octocat"
        }
      JSON
    end

    # As Ctrl+X and Ctrl+V do, which are other keys on a Mac.
    def edit(command)
      cdp "Input.dispatchKeyEvent", type: "keyDown", commands: [ command ]
    end

    def leave_and_go_back
      click_on "All components"
      assert_selector "h1", text: "Components"
      go_back
      assert_selector "h1", text: "Events"
    end
end
