require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"
require "test_helpers/flow_parts_test_helper"
require "test_helpers/live_page_test_helper"
require "test_helpers/slack_test_helper"

# What a person writes in the editor of a connection stays theirs, and is what the destination gets.
class EditorTest < ApplicationSystemTestCase
  include DeliveryTestHelper
  include DesignAudit
  include FlowPartsTestHelper
  include LivePageTestHelper
  include SlackTestHelper

  setup do
    Event.delete_all
    @source = sources(:github)
    receive "star", action: "created", sender: { login: "ben" }
    commits = [ { id: "0f6bd3abc", message: "Round prices" }, { id: "84b0cd2de", message: "Add tax" } ]
    receive "push", ref: "refs/heads/main", commits:, sender: { login: "ana" }
    @connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
  end

  test "a message is what a person typed, broke, pasted, deleted and took back" do
    open_connection

    message_field.click
    send_keys " from "
    pick "login"
    assert_preview "Hello from ana"
    send_keys "on", :enter, :enter, "main"
    assert_preview "Hello from ana on\n\nmain"

    send_keys(*[ :backspace ] * 10) # the words, both line breaks, the space that the field brought, and the field
    assert_preview "Hello from"
    press "undo"
    assert_preview(/\AHello from ana/)

    press "selectAll"
    send_keys :backspace
    assert_selector "#draft-output .alert", text: "the text is empty"
    compose "café"
    send_keys " and "
    paste %(<b data-part="label">bold</b> <i>words</i>), "bold words\nof another page"
    send_keys :enter, "the end", :enter
    assert_preview "café and bold words\nof another page\nthe end"

    click_on "Save"
    assert_text "Updated github to deploys."
    assert_equal sending("café and bold words\nof another page\nthe end\n"), @connection.reload.transform
  end

  test "the editor says what to do when postie does not take what a person wrote" do
    open_connection

    execute_script <<~JS
      const long = Object.assign(document.createElement("input"), { type: "hidden", name: "long", value: "x".repeat(600_000) })
      document.querySelector("#draft-form").append(long)
    JS
    message_field.click
    send_keys " and more"
    assert_selector "[role=alert]", text: "postie cannot take this. Make the message shorter."

    execute_script "document.querySelector('#draft-form [name=long]').remove()"
    Membership.where(user: users(:one)).delete_all # as when somebody else presses Remove
    send_keys " and more"
    assert_selector "[role=alert]", text: "postie did not take this. Load the page again."
    assert_no_text "Make the message shorter"
  end

  test "a field that a person drops into the text stays there, and their next words stand behind it" do
    open_connection
    message_field.click
    find("h1").click

    drop "ref", at: message_field
    send_keys "then "

    assert_preview "refs/heads/main then Hello"
  end

  test "no drag starts within a text, where Safari would lose the words" do
    open_connection

    is_allowed = evaluate_script(<<~JS, message_field)
      arguments[0].dispatchEvent(new DragEvent("dragstart", { bubbles: true, cancelable: true }))
    JS

    assert_not is_allowed
  end

  test "an answer leaves alone the text in which a person writes, and the list of events" do
    open_connection
    message_field.click
    text = page.active_element

    receive "push", ref: "refs/heads/next", sender: { login: "cleo" }
    send_keys " one"
    assert_preview "Hello one"
    send_keys " two"

    assert_preview "Hello one two"
    assert_equal text, page.active_element
    assert_no_text "cleo"
  end

  test "when the event that a person looks at is gone, the next answer opens another one" do
    open_connection
    @source.events.where(topic: "push").destroy_all

    message_field.click
    send_keys " there"

    assert_selector "details[open] .editor-event[aria-current=true]", text: "ben"
    assert_preview "Hello there"
  end

  test "an answer to older words takes no later ones away, also when the person goes on to another field" do
    open_connection
    slowly(0.5, 0.5) do
      message_field.click
      send_keys " one"
      sleep 0.4 # The words are on their way.
      send_keys " two", :tab
      assert_preview "Hello one two"
    end
  end

  test "keys go where a person went while an answer was drawn" do
    open_connection
    message_field.click
    assert_selector "[aria-label='Search fields']", visible: :all
    execute_script <<~JS # on a slow computer
      const draw = requestAnimationFrame
      window.requestAnimationFrame = (callback) => setTimeout(() => draw(callback), 200)
      const button = document.querySelector("[title='Add a field to the message']")
      addEventListener("turbo:before-stream-render", () => setTimeout(() => button.click()), { once: true })
    JS

    send_keys " there "
    assert_selector ":focus[aria-label='Search fields']"
    assert_preview "Hello there"
    send_keys "ref", :enter

    assert_preview "Hello there refs/heads/main"
  end

  test "a letter comes where the caret is, before, between and behind the fields of each line" do
    open_connection_with field("body.ref"), words("\n"), field("body.sender.login"), field("body.sender.login")

    message_field.click
    press "moveToBeginningOfDocument"
    send_keys "a", :right, "b", :right, "c", :right, "d", :right, "e"

    assert_preview "arefs/heads/mainb\ncanadanae"
  end

  test "a line that a person pastes before a field stands on its own, also when they wrote right behind that field" do
    open_connection_with field("body.ref"), words(" by hand")

    message_field.click
    press "selectAll"
    send_keys :left, :right
    type ":2"
    press "moveToBeginningOfDocument"
    paste "", "Now\n"
    type "x"

    assert_preview "Now\nxrefs/heads/main:2 by hand"
  end

  test "a field that ends a line comes back as a field after a person cuts it out" do
    open_connection_with words("by "), field("body.ref")

    message_field.click
    press "moveToEndOfDocument"
    send_keys %i[ shift left ]
    clipboard = cut
    press "moveToBeginningOfDocument"
    paste(*clipboard)

    assert_preview "refs/heads/main by"
    assert_selector ".flow-text .flow-pill", count: 1
  end

  test "beside a field, a person breaks a line, deletes and takes back as anywhere else" do
    open_connection_with field("body.ref"), field("body.sender.login"), words(" pushed")

    message_field.click
    press "moveToBeginningOfDocument"
    send_keys :right, :enter
    press "undo"
    type "-"
    send_keys :enter, "x"
    assert_preview "refs/heads/main-\nxana pushed"
    send_keys :backspace, :backspace, :right, :backspace
    assert_preview "refs/heads/main- pushed"
    press "undo"
    send_keys "y"

    assert_preview "refs/heads/main-anay pushed"
  end

  test "after an undo a person writes on where they were, also when it takes back a search in a closed menu" do
    open_connection
    message_field.click

    send_keys " by "
    pick "login"
    assert_preview "Hello by ana"
    press "undo"
    press "undo"
    type "me"

    assert_preview "Hello by me"
  end

  test "after an undo and a redo beside a space a person writes on where they were" do
    open_connection_with words("Hi there")

    message_field.click
    press "moveToBeginningOfDocument"
    send_keys :right, :right
    click_on "Insert a mention"
    find(".menu-item", text: "@here").click
    assert_preview "Hi @here  there"
    press "undo"
    type " "
    press "undo"
    press "redo"
    type "!"

    assert_preview "Hi ! there"
  end

  test "an input method writes over a field that begins the text" do
    open_connection_with field("body.ref"), words(" by hand")

    message_field.click
    press "selectAll"
    compose "café"

    assert_preview "café"
  end

  test "after an undo a person writes on where they were, also when they have shaped a field since" do
    open_connection_with field("body.sender.login"), words(" to "), field("body.ref")

    message_field.click
    press "moveToBeginningOfDocument"
    send_keys :enter
    all(".flow-text .flow-pill").last.click
    find(".menu-item", text: "UPPER CASE").click
    assert_preview "ana to REFS/HEADS/MAIN"
    press "undo"
    type "Now "

    assert_preview "Now ana to REFS/HEADS/MAIN"
  end

  test "a letter takes the place of what a person selected, also where that ends within a field" do
    open_connection_with field("body.ref"), words(" by hand")

    message_field.click
    execute_script(<<~JS, message_field)
      const words = arguments[0].lastChild.previousSibling
      getSelection().setBaseAndExtent(words, 3, arguments[0].querySelector(".pill-value").firstChild, 4)
    JS
    type "x"

    assert_preview "x hand"
  end

  test "a letter leaves a field beside what a person selected, also after an answer" do
    open_connection_with field("body.ref"), words(" by hand")

    message_field.click
    slowly(0.5) do
      type "!"
      execute_script(<<~JS, message_field)
        const value = arguments[0].querySelector(".pill-value").firstChild
        getSelection().setBaseAndExtent(value, value.length, arguments[0].lastChild.previousSibling, 3)
      JS
      assert_preview "refs/heads/main by hand!"
    end
    type "x"

    assert_preview "refs/heads/mainx hand!"
  end

  test "letters that a person takes back from an input method leave the caret before a field" do
    open_connection_with field("body.ref"), words(" by hand")

    message_field.click
    press "moveToBeginningOfDocument"
    cdp "Input.imeSetComposition", text: "e", selectionStart: 1, selectionEnd: 1
    cdp "Input.imeSetComposition", text: "", selectionStart: 0, selectionEnd: 0
    type "On "

    assert_preview "On refs/heads/main by hand"
  end

  test "a person takes away a field, also where the text has kept the focus as in Safari" do
    emulate scheme: "light", width: 390, touch: true
    open_connection_with field("body.ref"), words(" by hand")

    find(".flow-text .flow-pill").click
    assert_text "Remove this field"
    execute_script "arguments[0].focus()", message_field
    find(".menu-item", text: "Remove this field").click

    assert_preview "by hand"
  end

  test "what a person writes on a field that they pressed, or puts there, stands behind it" do
    open_connection_with field("body.ref"), words(" by hand")

    find(".flow-text .flow-pill").click
    assert_text "Remove this field"
    send_keys :escape, "!"
    find(".flow-text .flow-pill").click
    assert_text "Remove this field"
    send_keys :escape
    click_on "+ Field"
    send_keys "login", :enter
    assert_preview "refs/heads/mainana ! by hand"

    find(".flow-text .flow-pill", text: "ana").click
    find(".menu-item", text: "Remove this field").click
    assert_preview "refs/heads/main ! by hand"
  end

  test "a tap between the lines of a long field puts the caret behind it" do
    emulate scheme: "light", width: 390, touch: true
    @source.events.last.update!(body: { ref: "refs/heads/#{"a-long-name-" * 6}" }.to_json)
    open_connection_with field("body.ref"), words(" by hand")

    tap_between_lines_of find(".flow-text .flow-pill")
    assert_selector(".flow-text .flow-pill") do |pill|
      !evaluate_script("arguments[0].contains(getSelection().anchorNode)", pill)
    end
    send_keys "!"

    assert_preview(/-! by hand\z/)
  end

  test "a field goes to the line that a person left, also when postie has drawn the text since" do
    open_connection_with words("By \nwith love")

    message_field.click
    press "moveToBeginningOfDocument"
    slowly(0.5) do
      send_keys :end, "/", "login", :enter
      find("h1").click # before the answer is there, which draws the text then
      assert_preview "By ana\nwith love"
    end
    click_on "+ Field"
    send_keys "ref", :enter

    assert_preview "By ana refs/heads/main\nwith love"
  end

  test "an answer that moves the text leaves the caret there, and a mention that a person asked for comes once" do
    open_connection

    slowly(1.5) do
      add_step "Route"
      message_field.click
      send_keys " to "
      click_on "Insert a mention"
      find("[aria-label='Insert a mention'] input").send_keys "U04MINAPRK", :enter
      assert_selector ".flow-text .flow-pill"
      assert_selector ".flow-route"
      send_keys "too"
    end

    assert_preview "Hello to @U04MINAPRK too"
  end

  test "an undo takes back no words from before an answer that moved the text" do
    open_connection_with field("body.ref"), words(" is here")

    message_field.click
    press "moveToBeginningOfDocument"
    send_keys "Now", :enter
    type "x"
    add_step "Route"
    assert_selector ".flow-route"
    message_field.click
    2.times { press "undo" }
    press "moveToEndOfDocument"
    type "!"

    assert_preview "Now\nxrefs/heads/main is here!"
  end

  test "an open menu of fields stays under a person when an answer brings one about another event" do
    steps = [ filter_step("s1", rule("event.kind", "is", "push")), send_step("s2", words("Hello ")) ]
    @connection.update!(transform: { "steps" => steps })
    open_connection
    assert_selector "[aria-label='Search fields']", visible: :all

    slowly(0.5) do
      find("[aria-label=Value]").set "star · created"
      click_on "+ Field"
      send_keys "log"
      assert_text "This event does not come here. The fields show star · created"
      send_keys "in", :enter
    end
    assert_selector "[aria-label='Message text'] .flow-pill", count: 1
    assert_selector "[popover][aria-label='Fields']", count: 1, visible: :all
  end

  test "the pills show the event that a person chose, also when they write on before its answer is there" do
    open_connection_with words("By "), field("body.sender.login")

    slowly(0.5) do
      find(".editor-event", text: "ana").send_keys :escape
      find("summary", text: "star").click
      message_field.click
      assert_selector ".flow-text .flow-pill", text: "ben"
    end

    assert_preview "By ben"
  end

  test "a person who closes the menu of fields writes on where they were" do
    open_connection
    message_field.click

    click_on "+ Field"
    assert_selector ":focus[aria-label='Search fields']"
    send_keys :escape
    type "!"

    assert_preview "Hello!"
  end

  test "the hint of an empty text stands there alone, and never over words" do
    open_connection
    assert_equal "none", hint_of_message

    message_field.click
    press "selectAll"
    send_keys :backspace

    assert_match "Write the message", hint_of_message
  end

  test "the menu of fields shows those that have the words of a person, and stays as large" do
    open_connection
    click_on "+ Field"
    assert_selector ".menu-item", text: "ref"
    menu = find("[popover][aria-label='Fields']")

    assert_no_difference -> { menu.rect.height } do
      send_keys "login"
      assert_equal [ "sender.login" ], all(".menu-item .pill-name", count: 1).map(&:text)
    end
  end

  test "a press holds when a person goes on to type before its answer is there" do
    steps = [ filter_step("s1", rule("event.kind", "is", "push")), send_step("s2", words("Hello")) ]
    @connection.update!(transform: { "steps" => steps })
    open_connection

    slowly(0.5) do
      find("[aria-label='Delete this rule']").click
      message_field.click
      send_keys " there"
      assert_preview "Hello there"
    end

    assert_no_selector ".flow-rule"
  end

  test "words that postie is slow to take never come after later ones" do
    open_connection
    slowly(1) do
      message_field.click
      send_keys " one"
      sleep 0.3
      send_keys " two"
      assert_preview "Hello one two"
    end

    sleep 1
    refresh
    assert_preview "Hello one two"
  end

  test "while postie does not answer, the page says so, and postie has all of it later" do
    open_connection
    message_field.click

    offline do
      send_keys " there"
      assert_text "postie does not answer. What you write stays here, and postie tries again."
    end

    assert_preview "Hello there"
    assert_no_text "postie does not answer."
  end

  test "the last letters are there when a person leaves the page while a slow line still carries them" do
    open_connection
    message_field.click
    slow_the_line
    send_keys " there"
    sleep 0.25 # The request goes out 0.15 seconds after the last key.
    click_on "Sources"
    assert_selector "h1", text: "Sources"

    go_back
    assert_preview "Hello there"
  end

  test "the value of a rule is there when a person presses Enter in it and leaves at once" do
    steps = [ filter_step("s1", rule("event.kind", "is", "push")), send_step("s2", words("Hello")) ]
    @connection.update!(transform: { "steps" => steps })
    open_connection
    slow_the_line

    find("[aria-label=Value]").click
    press "selectAll"
    send_keys "release", :enter
    click_on "Sources"
    assert_selector "h1", text: "Sources"

    go_back
    assert_text "Skipped at Only continue if"
    assert_equal "release", find("[aria-label=Value]").value
  end

  test "a draft is there after a visit to another page right after the last key, and says that it is not saved" do
    open_connection
    message_field.click
    send_keys " there"
    click_on "Sources"
    assert_selector "h1", text: "Sources"

    go_back
    assert_preview "Hello there"
    assert_text "Not saved. postie still sends what was saved"
    assert_equal sending("Hello"), @connection.reload.transform

    click_on "Discard draft"
    assert_no_selector "dialog[autofocus], dialog:focus"
    within("#discard-draft") { click_on "Discard" }
    assert_preview "Hello"
    assert_text "Saved less than a minute ago"
  end

  test "a menu that a person closes right after a key in it stays closed, and the field has what they typed" do
    open_connection_with field("body.ref"), words(" by ")

    find(".flow-text .flow-pill").click
    click_on "First 7 characters"
    find("[aria-label=Characters]").set "4"
    send_keys :escape
    message_field.click
    press "moveToEndOfDocument"
    sleep 0.4 # The menu waits a moment for the next key before it shows what comes of them.
    type "ana"

    assert_preview "refs by ana"
    assert_no_selector "[popover]:popover-open"
  end

  test "a person writes a line for each item of a list, and shapes what stands in it" do
    open_connection

    message_field.click
    send_keys :enter
    pick "commits"
    find(".flow-text .flow-pill", text: "2 items").click
    click_on "For each item, one line"
    find("[aria-label='Text for each of commits']").click
    send_keys "- "
    pick "id"
    find(".flow-each .flow-pill").click
    click_on "First 7 characters"
    find("[aria-label=Characters]").set "4"
    assert_selector ".menu-head .flow-result", exact_text: "0f6b"
    send_keys :escape
    find("[aria-label='Text for each of commits']").click
    pick "message"

    assert_preview "Hello\n- 0f6b Round prices\n- 84b0 Add tax"
    fill_in "at most", with: "1"
    assert_preview "Hello\n- 0f6b Round prices\n…and 1 more"
  end

  test "two texts for the items of one list stay two while a person writes" do
    ids = each_of("body.commits", field("id"), id: "e1")
    messages = each_of("body.commits", field("message"), id: "e5")
    open_connection_with ids, words("\n"), messages

    2.times do
      message_field.click
      send_keys "!"
      find("h1").click
      sleep 0.4 # The answer draws the text.
    end

    assert_preview "0f6bd3abc\n84b0cd2de\nRound prices\nAdd tax!!"
  end

  test "a choice in the menu of a field leaves what a person has just typed there, or chosen" do
    open_connection_with field("body.ref")

    find(".flow-text .flow-pill").click
    click_on "Replace…"
    find("[aria-label='Text to find']").set "refs"
    find("[aria-label=Replacement]").set "R&D"
    click_on "UPPER CASE"
    click_on "First 7 characters"

    assert_preview "R&D/HEA"
    assert_selector ".flow-text .flow-pill", text: "R&D/HEA"
  end

  test "a format of the text that a person chooses right after a link goes before that link" do
    @source.events.last.update!(body: { ref: "refs/heads/main", url: "https://example.com/1" }.to_json)
    open_connection_with field("body.ref")

    find(".flow-text .flow-pill").click
    assert_text "Link to url"
    slow_the_line
    click_on "Link to url"
    click_on "UPPER CASE"

    assert_selector ".output-message-body a", text: "REFS/HEADS/MAIN"
  end

  test "a key right after a format was taken away goes to its own format, and so do the next ones" do
    open_connection_with field("body.ref")

    find(".flow-text .flow-pill").click
    click_on "UPPER CASE"
    click_on "First 7 characters"
    assert_selector "[aria-label=Characters]"
    slow_the_line
    find("[title='Remove this format']", match: :first).click
    find("[aria-label=Characters]").set "1"
    assert_selector ".menu-head .flow-result", exact_text: "r"
    send_keys "0"

    assert_preview "refs/heads"
  end

  test "a person can take a format away from a field right after a key in another one" do
    open_connection_with field("body.ref")

    find(".flow-text .flow-pill").click
    click_on "UPPER CASE"
    click_on "First 7 characters"
    find("[aria-label=Characters]").set "4"
    find("[title='Remove this format']", match: :first).click

    assert_preview "refs"
    assert_selector ".flow-text .flow-pill", text: "refs"
  end

  test "a case comes from a value that a person picks, or from a field that they drag" do
    open_connection
    add_step "Route"
    click_on "+ Case"
    select "sender.login", from: "Values of"
    click_on "sender.login is ben"
    assert_text "takes star · created"
    send_keys :escape
    find("[aria-label='Delete this case']").click

    drag "ref", ".flow-route"
    assert_field with: "refs/heads/main", count: 2 # the name of the case, and the value of its rule
    assert_text "takes push"

    drag "sender", ".flow-case" # an object
    assert_selector ".flow-case .flow-rule", count: 2
  end

  test "a person builds a message with the keyboard alone" do
    open_connection
    find_button("Add a step here", match: :first).send_keys :enter
    send_keys :tab, :enter
    find("[title^='Add a rule']").send_keys :enter
    assert_selector ":focus[aria-label='Search fields']"
    send_keys "kind", :enter
    assert_selector ".flow-kinds", exact_text: "push passes"

    message_field.send_keys " ", "/", "ref", :enter, :arrow_left, :arrow_left
    message_field.find(".flow-pill").send_keys :enter
    assert_text "Text after"
    find(".menu-item", text: 'Text after "refs/heads/"').send_keys :enter
    assert_preview "Hello main"

    find("[aria-label=Value]").send_keys :backspace, "h", :enter # which presses no other button of the page
    find("[aria-label='Delete this rule']").send_keys :enter
    assert_text "No rules yet"
    assert_selector ":focus", text: "+ Rule"
    assert_text "Not saved."
    assert_empty find("#test-result", visible: :all).text(:all)
  end

  test "after a person deletes a rule with the keyboard, they are at the button for another one of the same case" do
    cases = %w[ push issues ].map.with_index(1) do |kind, number|
      { "id" => "c#{number}", "label" => kind, "match" => "all", "rules" => [ rule("event.kind", "is", kind) ],
        "steps" => [ send_step("s#{number}", words(kind)) ] }
    end
    route = { "id" => "r1", "type" => "route", "cases" => cases, "otherwise" => [ send_step("s3", words("Hello")) ] }
    @connection.update!(transform: { "steps" => [ route ] })
    sign_in_as users(:one)
    visit edit_connection_path(@connection)

    within ".flow-case", text: "Else if" do
      find("[aria-label='Delete this rule']").send_keys :enter
      assert_text "No rules yet"
      assert_selector ":focus", text: "+ Rule"
    end
  end

  test "a phone shows one pane at a time, and the result of a test wherever the person is" do
    slack = start_slack
    destinations(:deploys).update!(webhook_url: "#{slack.url}/services/deploys")
    emulate scheme: "light", width: 390, touch: true
    open_connection
    message_field.click
    send_keys " there"
    assert_no_selector "#editor-output"

    find(".page-header summary").click
    click_on "Send test"
    assert_text "Slack answered 200 OK."
    assert_equal [ "Hello there" ], texts_sent_to(slack)
    assert_preview "Hello there"

    page.active_element.send_keys :tab
    find("[role=tab]", text: "Output").send_keys :right
    assert_equal "Input", page.active_element.text
    assert_selector ".editor-event", text: "push"
    assert_no_selector "#editor-output"
  end

  test "on a phone a menu is a sheet at the bottom, and what a person searches stands above the keyboard" do
    emulate scheme: "light", width: 390, touch: true
    open_connection

    find("[title='Insert a mention']").click
    assert_equal [ 0, 390 ], [ open_menu.rect.x, open_menu.rect.width ]
    assert_equal 900, bottom_of(open_menu)
    send_keys :escape
    click_on "+ Field"

    assert_operator find(".menu-item", text: "sender.login").rect.y, :<, 450
  end

  test "a menu that opens under the finger on a phone takes no second press" do
    steps = [ filter_step("s1", rule("event.kind", "is", "push")), send_step("s2", words("Hello")) ]
    @connection.update!(transform: { "steps" => steps })
    emulate scheme: "light", width: 390, touch: true
    open_connection

    button = find("[title='Insert a mention']")
    button.double_click

    assert_text "Notifies everyone in the channel"
    assert_operator open_menu.rect.y, :<, button.rect.y
    assert_no_selector ".flow-text .flow-pill"
  end

  test "on a phone the menu of mentions takes the keyboard away, and a choice stands where the caret was" do
    emulate scheme: "light", width: 390, touch: true
    open_connection
    message_field.click
    send_keys " there", *[ :arrow_left ] * 6

    find("[title='Insert a mention']").click
    assert_no_selector "[aria-label='Message text']:focus"
    find(".menu-item", text: "@here").click
    send_keys "you"

    assert_preview "Hello @here you there"
  end

  test "on a phone a press beside a menu closes it, and presses nothing else" do
    emulate scheme: "light", width: 390, touch: true
    open_connection
    click_on "Add a step here", match: :first
    assert_text "Only continue if"

    press_at find("[aria-label='Delete this step']").rect
    assert_no_selector "[popover]:popover-open"
    message_field.click
    send_keys " there"

    assert_preview "Hello there"
  end

  test "a menu stays on the side where it opens when more comes into it" do
    %w[ cleo dan eve finn gus hana ].each { |login| receive "issues", sender: { login: } }
    filter = filter_step("s1", *[ rule("event.kind", "is not", "ping") ] * 4)
    route = { "id" => "s2", "type" => "route", "cases" => [], "otherwise" => [ send_step("s3", words("Hello")) ] }
    @connection.update!(transform: { "steps" => [ filter, route ] })
    emulate scheme: "light", width: 1440, touch: false
    open_connection

    click_on "+ Case"
    assert_selector ".menu-item", text: "event.kind is push"
    assert_no_difference -> { bottom_of(open_menu) } do
      select "sender.login", from: "Values of"
      assert_selector ".menu-item", text: "sender.login is gus"
    end
  end

  test "the menu of a text that is higher than the window opens in the middle of the window" do
    @connection.update!(transform: sending("\n" * 40))
    emulate scheme: "light", width: 1440, touch: false
    sign_in_as users(:one)
    visit edit_connection_path(@connection)
    assert_selector "[aria-label='Search fields']", visible: :all

    message_field.click
    send_keys "/"

    assert_in_delta open_menu.rect.y, 900 - bottom_of(open_menu), 1
  end

  test "the first event of a source comes by itself, and leaves what a person writes as it is" do
    sign_in_as users(:one)
    visit new_connection_path
    select "shop", from: "Source"
    assert_text "No events yet"
    find("[aria-label='Message text']").click
    send_keys "!", :arrow_left

    sources(:shop).receive Webhook.new(headers: {}, body: { type: "order.paid" }.to_json)
    assert_selector ".editor-event", text: "order.paid", wait: CATCH_UP
    send_keys "Hey"

    assert_preview(/shopHey!\z/)
  end

  test "an open menu stays as it is while the page refreshes" do
    sign_in_as users(:one)
    visit new_connection_path
    select "shop", from: "Source"
    assert_text "No events yet"
    add_step "Route"
    click_on "+ Case"
    assert_button "Empty case: write its rules"

    sources(:shop).receive Webhook.new(headers: {}, body: { type: "order.paid" }.to_json)
    assert_selector ".editor-event", text: "order.paid", wait: CATCH_UP

    assert_button "Empty case: write its rules"
  end

  test "a second press on Save, once the list is there, opens no other connection" do
    receive_event @source, { @connection => :delivered }
    open_connection
    message_field.click
    send_keys " there"
    save = find_button("Save").rect

    press_at save
    assert_text "Updated github to deploys."
    press_at save
    sleep 0.3

    assert_current_path connections_path
    assert_equal sending("Hello there"), @connection.reload.transform
  end

  private
    def receive(kind, **body)
      @source.receive Webhook.new(headers: { "x-github-event" => kind }, body: body.to_json)
    end

    def open_connection
      sign_in_as users(:one)
      visit edit_connection_path(@connection)
      assert_preview "Hello"
    end

    def open_connection_with(*parts)
      @connection.update!(transform: { "steps" => [ send_step("s1", *parts) ] })
      sign_in_as users(:one)
      visit edit_connection_path(@connection)
      assert_selector "[aria-label='Search fields']", visible: :all
    end

    # The fields of a menu come a moment after its text, and a person is never as quick as a test.
    def pick(field)
      assert_selector ".flow-text-box:has(:focus) [aria-label='Search fields']", visible: :all
      send_keys "/", field, :enter
    end

    def add_step(name)
      click_on "Add a step here", match: :first
      click_on name
    end

    def open_menu
      find("[popover]:popover-open")
    end

    def bottom_of(element)
      element.rect.y + element.rect.height
    end

    def message_field
      find("[aria-label='Message text']")
    end

    def hint_of_message
      evaluate_script('getComputedStyle(arguments[0], "::before").content', message_field)
    end

    def assert_preview(text)
      assert_selector(".output-message-body", visible: :all) do |body|
        [ body.text, body.text(:all) ].any? { |shown| text === shown.strip }
      end
    end

    def press_at(box)
      x, y = box.x + box.width / 2, box.y + box.height / 2
      page.driver.browser.action.move_to_location(x.round, y.round).click.perform
    end

    def tap_between_lines_of(pill)
      x, y = evaluate_script(<<~JS, pill)
        (() => {
          const [ line ] = arguments[0].getClientRects()
          return [ line.x + line.width / 2, line.bottom + 2 ]
        })()
      JS
      page.driver.browser.action.move_to_location(x.round, y.round).click.perform
    end

    # At the caret, wherever the browser has it.
    def type(words)
      page.driver.browser.action.send_keys(words).perform
    end

    # The shortcut for a command of the browser, whatever keyboard the computer has.
    def press(command)
      cdp "Input.dispatchKeyEvent", type: "keyDown", commands: [ command ]
    end

    # As an input method does, letter by letter.
    def compose(words)
      (1..words.size).each do |length|
        cdp "Input.imeSetComposition", text: words.first(length), selectionStart: length, selectionEnd: length
      end
      cdp "Input.insertText", text: words
    end

    # Without the real clipboard, which all browsers of a computer share.
    def cut
      evaluate_script(<<~JS)
        (() => {
          const clipboardData = new DataTransfer()
          document.activeElement.dispatchEvent(new ClipboardEvent("cut", { clipboardData, bubbles: true, cancelable: true }))
          return [ clipboardData.getData("text/html"), clipboardData.getData("text/plain") ]
        })()
      JS
    end

    def paste(html, text)
      execute_script(<<~JS, html, text)
        const clipboardData = new DataTransfer()
        clipboardData.setData("text/html", arguments[0])
        clipboardData.setData("text/plain", arguments[1])
        document.activeElement.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }))
      JS
    end

    def drag(field, target)
      find(".tree-key", exact_text: field).drag_to find(target, match: :first)
    end

    # As the browser does it, at the start of a text.
    def drop(field, at:)
      html = evaluate_script(<<~JS, find(".tree-key", exact_text: field))
        (() => {
          const dataTransfer = new DataTransfer()
          arguments[0].dispatchEvent(new DragEvent("dragstart", { dataTransfer, bubbles: true }))
          return dataTransfer.getData("text/html")
        })()
      JS
      data = { items: [ { mimeType: "text/html", data: html } ], dragOperationsMask: 1 }
      %w[ dragEnter dragOver drop ].each do |type|
        cdp "Input.dispatchDragEvent", type:, x: at.rect.x + 10, y: at.rect.y + 20, data:
      end
    end

    # The first changes of the draft take so many seconds each.
    def slowly(*seconds, &)
      changes = ->(payload) { payload[:controller].start_with?("Connections::Drafts") && payload[:method] != "GET" }
      wait = ->(payload) { sleep seconds.shift.to_f if changes.call(payload) }
      as_starts "process_action.action_controller", wait, &
    end

    # Each request takes a second until it goes out.
    def slow_the_line
      execute_script(<<~JS)
        const { fetch } = window
        window.fetch = async (...request) => {
          await new Promise((go) => setTimeout(go, 1000))
          return fetch(...request)
        }
      JS
    end

    def offline
      cdp "Network.enable"
      cdp "Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1
      yield
    ensure
      cdp "Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1
    end
end
