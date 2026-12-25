require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class NoticesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

  teardown { stop_emulating }

  test "what a page shows by itself moves nothing down, what it does not has a notice for everyone, below the title, and a screen reader has both" do
    event = receive_event(sources(:github), { connect(sources(:github)) => :failed })
    emulate(scheme: "light", width: 390, touch: true)
    sign_in_as users(:one)

    visit event_path(event)
    top = top_of_page
    click_on "Send again"
    assert_text "On its way"
    assert_equal [ top, 0 ], [ top_of_page, evaluate_script("scrollY") ], "the page stays where it was"
    assert_equal "inset(50%)", find("#flash-notice", visible: :all).style("clip-path")["clip-path"], "nothing of it is on the screen"
    assert_equal "Sending 1 delivery again.", heard

    visit source_path(sources(:github))
    top = top_of_page
    find("summary", text: "More for github").click
    click_on "Send a sample"
    assert_selector "#flash-notice", text: /\ASent a sample\. It is event \d+\.\z/
    assert_equal top, top_of_page, "it comes below the title"
    assert_equal find("#flash-notice").text, heard
  end

  test "on a phone, the first screen has the notice of what comes of a click further down, and the one Undo of a deletion" do
    github, meta = sources(:github), Source.create!(name: "Company page", kind: "meta")
    connect(sources(:shop), "Shop orders")
    connect(meta, "Page posts")
    %w[ a b c d e ].each { connect(meta, it).pause } # So the events begin below what needs a person.
    event = receive_event(github, %w[ alerts audit data design eng ops ].to_h { [ connect(github, it), :delivered ] })
    event.deliveries.update_all(delivered_at: 2.hours.ago)
    cdp "Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true
    sign_in_as users(:one)

    visit new_resend_path(event_ids: [ event.id ])
    check "1 arrived already: github to eng"
    click_on "Send again"
    assert_first_screen has: "Sending 1 delivery again.", lacks: "Sent again by one@example.com"

    visit event_path(event)
    find("[aria-label='Send again to ops…']").click
    click_on "Send again"
    assert_first_screen has: "Sending 1 delivery again.", lacks: "one@example.com sent the event once more at"

    visit source_path(meta)
    click_on "Send Meta's check"
    assert_text "The check came just now, and postie answered 200."
    assert_equal "inset(50%)", find("#flash-notice", visible: :all).style("clip-path")["clip-path"], "the first screen has what came of it, where the person clicked"

    delete_audit
    assert_selector "button", text: "Undo", count: 1
    assert_equal "inset(50%)", find("#flash-notice", visible: :all).style("clip-path")["clip-path"], "the row has the Undo, so nobody has to see the notice"
    assert_equal "Deleting audit.", heard

    undo_ends = find(".going button").evaluate_script("this.getBoundingClientRect().bottom")
    bar = evaluate_script("innerHeight - document.querySelector('.shell-nav').getBoundingClientRect().top")
    click_on "Undo"
    assert_text "audit stays, and lost nothing."
    cdp "Emulation.setDeviceMetricsOverride", width: 390, height: (undo_ends + bar - 4).to_i, deviceScaleFactor: 1, mobile: true
    delete_audit
    assert_selector "#flash-notice button", text: "Undo"
  end

  private
    # Above the navigation, which is at the bottom of a phone. The page would lack the result there without its notice too.
    def assert_first_screen(has:, lacks:)
      assert_text lacks
      bottom = evaluate_script("document.querySelector('.shell-nav').getBoundingClientRect().top")
      assert_equal [ has, 0 ], [ find("#flash-notice").text, evaluate_script("scrollY") ]
      assert_includes 0..bottom, find("#flash-notice").evaluate_script("this.getBoundingClientRect().bottom")

      execute_script "document.querySelector('#flash-notice').remove()"
      results = all("main p, main .line-note", text: lacks).map { it.evaluate_script("this.getBoundingClientRect().top") }
      assert_operator results.min, :>=, bottom, "This is on the first screen, so it needs no notice."
    end

    def delete_audit
      visit edit_destination_path(Destination.find_by!(name: "audit"))
      click_button "Delete"
      click_on "Delete destination"
      assert_selector ".going", text: "audit is deleted in"
    end

    def top_of_page = evaluate_script("document.querySelector('h1').getBoundingClientRect().top + scrollY")

    # The words that Chrome gives a screen reader in the live region of the notice.
    def heard
      cdp "DOM.enable"
      nodeId = cdp("DOM.querySelector", nodeId: cdp("DOM.getDocument").dig("root", "nodeId"), selector: "#flash-notice")["nodeId"]
      status, words = %w[ status StaticText ].map { |role| cdp("Accessibility.queryAXTree", nodeId:, role:)["nodes"] }

      assert_equal 1, status.size
      words.map { it.dig("name", "value") }.join(" ")
    end
end
