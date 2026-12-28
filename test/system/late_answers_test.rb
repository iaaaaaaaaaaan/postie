require "application_system_test_case"
require "test_helpers/live_page_test_helper"

# What a person does last wins over what comes late.
class LateAnswersTest < ApplicationSystemTestCase
  include LivePageTestHelper

  teardown { line_with bytes_per_second: -1 }

  test "a person who goes on while the answer to a form still comes in is not taken back" do
    sign_in_as users(:one)

    begin_to_get_the_answer_to_a_form
    click_on "The wire"
    assert_stays_on wire_path

    begin_to_get_the_answer_to_a_form
    click_on "Delete"
    within("dialog") { click_on "Delete" }
    assert_stays_on sources_path
  end

  test "a refresh leaves the focus where a person has just put it" do
    visit new_session_path
    find_field("Email address").click
    execute_script <<~JS
      addEventListener("turbo:before-stream-render", () => document.activeElement.blur(), { once: true })
    JS

    refresh_page

    assert_no_selector "input:focus"
  end

  private
    # On a slow line, the rest of a page comes some seconds after its first part.
    def begin_to_get_the_answer_to_a_form
      visit source_path(sources(:github))
      find("summary", exact_text: "Change").click
      execute_script <<~JS
        addEventListener("turbo:submit-end", () => document.title = "Answered", { once: true })
      JS

      line_with bytes_per_second: 20_000
      click_on "Save"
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
