require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class NoticesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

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

  test "on a phone, a deletion has one Undo: in its row, or in the notice while that row is out of sight" do
    %w[ alerts audit data design eng ops ].each { connect(sources(:github), it) }
    cdp "Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true
    sign_in_as users(:one)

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
