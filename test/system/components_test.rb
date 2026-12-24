require "application_system_test_case"
require "test_helpers/design_audit"

class ComponentsTest < ApplicationSystemTestCase
  include DesignAudit

  # How many words the rows have, and which of them stand elsewhere on their line without the buttons.
  MOVED_BY_BUTTONS = <<~JS
    (() => {
      const words = [ ...document.querySelectorAll(".list-item :is(.list-title, .list-subtitle, .badge, .list-body)") ]
      const lefts = words.map(element => element.getBoundingClientRect().left)
      const without = new CSSStyleSheet()
      without.replaceSync(".button { display: none }")
      document.adoptedStyleSheets = [ without ]
      const moved = words.filter((element, i) => Math.abs(element.getBoundingClientRect().left - lefts[i]) > 0.5)
      document.adoptedStyleSheets = []
      return [ words.length, moved.map(element => element.textContent.trim()) ]
    })()
  JS

  teardown { stop_emulating }

  %w[ /components /components/explorer ].product([ 320, 1440 ]).each do |path, width|
    label = "#{path} at #{width}px"

    test "#{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      visit path

      assert_design label

      if path == "/components"
        words, moved = evaluate_script(MOVED_BY_BUTTONS)
        assert_operator words, :>, 0
        assert_empty moved, "a button in a row moves its name, its state or its words"
      end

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

  test "a menu closes on Escape, which gives the focus back, on a click outside it and when the focus leaves it" do
    visit components_explorer_path
    summary = find("summary", text: "All sources")

    summary.click
    find_link("github").send_keys :escape
    assert_no_link "github"
    assert summary.evaluate_script("this === document.activeElement")

    summary.click
    assert_link "github"
    find("h1").click
    assert_no_link "github"

    summary.click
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

  test "a dialog shows the focus to a person with a keyboard and not after a click, and gives it back on Escape" do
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

  test "Skip to content shows where it leads, the keyboard goes on from there, and a click on text there draws no ring" do
    visit components_explorer_path

    send_keys :tab, :enter
    assert_selector "#main:focus"
    assert_equal "solid", find("main").style("outline-style")["outline-style"]

    send_keys :tab
    assert_equal "none", find("main").style("outline-style")["outline-style"]
    assert_selector "main button[aria-label='Add a view']:focus"

    # A click must not give the focus to all that it is in, or the next key draws a ring around that.
    find("h1").click
    send_keys :shift
    assert_no_selector ":focus-visible"
  end

  # Safari zooms in on a field with smaller text. While Figtree loads, it hides a password behind a dot that Figtree lacks.
  test "Safari gets the text of each field in the size and the font that it needs, also on a phone on its side" do
    emulate(scheme: "light", width: 844, touch: true)
    visit components_path

    assert_equal [ "16px" ], all("main :is(input:not([type=hidden]), select, textarea)").map { it.style("font-size")["font-size"] }.uniq

    visit new_session_path
    assert_no_match "system-ui", find_field("Password").style("font-family")["font-family"]
  end

  test "an icon-only button shows its tooltip on focus until Escape, also after an earlier Escape" do
    visit components_explorer_path

    find("#main").send_keys :escape, :tab
    assert_selector ".tooltip-text", text: "Add a view"

    find("button[aria-label='Add a view']").send_keys :escape
    assert_no_selector ".tooltip-text"
  end

  test "a code block copies its code and says so for a moment" do
    visit components_explorer_path
    execute_script "window.later = []; window.setTimeout = (run, wait) => wait <= 5000 && later.push(run)"

    assert_copies_code do
      click_on "Copy"
      assert_text "Copied"
      execute_script "later.forEach(run => run())"
      assert_no_text "Copied"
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

  test "after Back, a log row is still open and closes again, and its code block no longer says that it copied" do
    visit components_explorer_path
    details = expand_row
    within details do
      click_on "Copy"
      assert_text "Copied"
    end

    leave_and_go_back
    assert_selector details
    assert_no_text "Copied"

    find(".log-toggle[aria-expanded=true]").click
    assert_no_selector details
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
