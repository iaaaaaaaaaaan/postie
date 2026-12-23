require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class NoticesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

  teardown { stop_emulating }

  { 1280 => false, 390 => true }.each do |width, touch|
    test "what a page shows by itself moves nothing down at #{width}px, and a screen reader has the notice" do
      github, orders = sources(:github), Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
      connection = connect(github)
      receive_event(github, { connection => :delivered }).deliveries.sole.update!(delivered_at: 2.hours.ago)
      event = receive_event(github, { connection => :failed })
      emulate(scheme: "light", width:, touch:)
      sign_in_as users(:one)

      visit source_path(github)
      assert_only_heard "Replaced the URL of github. The old one works for 1 day more." do
        click_on "Replace URL"
        within("dialog[open]") { click_on "Replace" }
        assert_text "URL replaced by one@example.com"
      end

      visit edit_destination_path(orders)
      assert_only_heard "Replaced the signing secret of orders." do
        click_on "Replace signing secret"
        within("dialog[open]") { click_on "Replace" }
        assert_text "Signing secret replaced by one@example.com"
      end

      visit event_path(event)
      assert_only_heard "Sending 1 delivery again." do
        click_on "Send again"
        assert_text "one@example.com sent it again at"
      end

      github.update!(name: "GitHub main")
      visit changes_path
      assert_only_heard(/\AUndid “Renamed by .+” on GitHub main\.\z/) do
        within(first(".change")) { click_on "Undo" }
        assert_text "Undone by one@example.com"
      end
    end

    test "what a page does not show at once has a notice for everyone at #{width}px" do
      emulate(scheme: "light", width:, touch:)
      sign_in_as users(:one)
      visit source_path(sources(:github))
      top = top_of_page

      click_on "Send a sample"

      assert_selector "#flash-notice", text: /\ASent a sample\. It is event \d+\.\z/
      assert_equal find("#flash-notice").rect.height + 16, top_of_page - top
      assert_match(/\ASent a sample\. It is event \d+\.\z/, heard)
    end

    test "a message that goes out again below the scene of a first run has a notice above it at #{width}px" do
      github = sources(:github)
      receive_event(github, { connect(github) => :delivered }).deliveries.sole.update!(delivered_at: Time.current)
      emulate(scheme: "light", width:, touch:)
      sign_in_as users(:one)
      assert_selector "h1", text: "deploys has your first message"
      top = top_of_page

      visit new_resend_path(event_ids: [ Event.last.id ])
      click_on "Send again"

      assert_selector "#flash-notice", text: "Sending 1 delivery again."
      assert_equal top, top_of_page, "it stands in the empty room above the scene"
    end
  end

  test "on a phone, the first screen has the notice of what comes of a click further down" do
    github, meta = sources(:github), Source.create!(name: "Company page", kind: "meta")
    connect(sources(:shop), "Shop orders")
    connect(meta, "Page posts")
    event = receive_event(github, %w[ alerts eng ops ].to_h { [ connect(github, it), :delivered ] })
    event.deliveries.update_all(delivered_at: 2.hours.ago)
    cdp "Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true
    sign_in_as users(:one)

    visit new_resend_path(event_ids: [ event.id ])
    check "1 arrived already: github to alerts"
    click_on "Send again"
    assert_first_screen has: "Sending 1 delivery again.", lacks: "Sent again by one@example.com"

    visit event_path(event)
    find("[aria-label='Send again to eng…']").click
    click_on "Send again"
    assert_first_screen has: "Sending 1 delivery again.", lacks: "one@example.com sent the event a second time at"

    visit source_path(meta)
    click_on "Send Meta's check"
    assert_first_screen has: "Sent Meta's check. postie answered 200.", lacks: "Sent from this page."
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

    def assert_only_heard(words)
      top = top_of_page
      yield

      assert_equal [ top, 0 ], [ top_of_page, evaluate_script("scrollY") ], "the page stays where it was"
      assert_equal "inset(50%)", find("#flash-notice", visible: :all).style("clip-path")["clip-path"], "nothing of it is on the screen"
      assert_operator words, :===, heard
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
