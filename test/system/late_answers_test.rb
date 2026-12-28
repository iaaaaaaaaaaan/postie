require "application_system_test_case"
require "test_helpers/flow_parts_test_helper"
require "test_helpers/live_page_test_helper"

# What a person does last wins over what comes late.
class LateAnswersTest < ApplicationSystemTestCase
  include FlowPartsTestHelper
  include LivePageTestHelper

  teardown { line_with bytes_per_second: -1 }

  test "a person who goes on while the answer to a form still comes in is not taken back" do
    sign_in_as users(:one)

    visit_source_and_begin_to_save
    click_on "The wire"
    assert_stays_on wire_path

    visit_source_and_begin_to_save
    click_on "Delete"
    within("dialog") { click_on "Delete" }
    assert_stays_on sources_path
  end

  test "a person who pauses a connection and types on while the answer comes in sees that it is paused" do
    visit_editor

    begin_to "Pause"
    find("[aria-label='Message text']").send_keys "!"

    assert_text "Not saved."
    assert_button "Resume"
  end

  test "a person who saves a connection and pauses it while the answer comes in sees what came of both" do
    visit_editor
    find("[aria-label='Message text']").send_keys "!"
    assert_text "Not saved."

    begin_to "Save"
    click_on "Pause"

    assert_text "Updated github to deploys."
    assert_text "Paused"
  end

  private
    def visit_source_and_begin_to_save
      visit source_path(sources(:github))
      find("summary", exact_text: "Change").click
      begin_to "Save"
    end

    def visit_editor
      source, destination = sources(:github), destinations(:deploys)
      connection = Connection.create!(source:, destination:, transform: sending("Hello"))
      sign_in_as users(:one)
      visit edit_connection_path(connection)
    end

    # On a slow line, the rest of an answer comes some seconds after its first part.
    def begin_to(button)
      execute_script <<~JS
        addEventListener("turbo:submit-end", () => document.title = "Answered", { once: true })
      JS
      line_with bytes_per_second: 20_000
      click_on button
      assert_title "Answered"
    end

    def assert_stays_on(path)
      assert_current_path path
      line_with bytes_per_second: -1
      refresh_page
      assert_current_path path
    end

    def line_with(bytes_per_second:)
      browser = page.driver.browser
      browser.execute_cdp "Network.enable"
      browser.execute_cdp "Network.emulateNetworkConditions",
        offline: false, latency: 0, downloadThroughput: bytes_per_second, uploadThroughput: -1
    end
end
