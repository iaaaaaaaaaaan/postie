require "application_system_test_case"
require "test_helpers/journey_test_helper"

# A person makes the message their own, and gets it from the next webhook on.
class ChangeMessageTest < ApplicationSystemTestCase
  include JourneyTestHelper

  setup do
    connect_github_to_slack "#{@slack.url}/services/engineering", events: %w[ pull_request ]
    @github.open_pull_request 41, "Let guests check out", by: "ada"
    assert_message "pull_request by ada in acme/shop"
    @github.push_to_pull_request 38, "Send a receipt by mail", by: "ben"
    assert_message "pull_request by ben in acme/shop"
    @postie.wait_a_day
  end

  test "an owner writes a message, lets only new pull requests through, and Slack gets what the editor showed" do
    visit "/"
    open_connection
    find(".editor-event", text: "pull_request · opened").click
    assert_preview "pull_request by ada in acme/shop"

    find("[aria-label='Message text']:last-child").click
    send_keys(*[ :backspace ] * 11) # Three fields, and the text between them.
    send_keys "New pull request: "
    click_on "Add a field to the message"
    click_on "pull_request.title"
    assert_preview "New pull request: Let guests check out"

    click_on "Add a step here", match: :first
    click_on "Only continue if"
    click_on "+ Rule"
    find(".menu-item", text: /\Aaction\b/).click
    assert_only_new_pull_requests_pass

    click_on "Connections"
    assert_selector "h1", text: "Connections"
    go_back
    assert_preview "New pull request: Let guests check out"
    assert_only_new_pull_requests_pass

    click_on "Save"
    assert_text "Updated GitHub to engineering."
    click_on "GitHub to engineering"
    assert_preview "New pull request: Let guests check out"
    refresh
    assert_preview "New pull request: Let guests check out"
    assert_only_new_pull_requests_pass

    @github.open_pull_request 42, "Show prices with tax", by: "cleo"
    assert_message "New pull request: Show prices with tax"
    @github.push_to_pull_request 42, "Show prices with tax", by: "cleo"
    assert_no_other_message

    click_on "The wire"
    assert_selector ".line", text: /synchronize.*Skipped/m
    assert_selector ".line", text: /opened.*Delivered/m, count: 2 # The other one is from yesterday.
  end

  private
    def open_connection
      click_on "Connections"
      assert_selector "h1", text: "Connections" # The wire has a link of the same name.
      click_on "GitHub to engineering"
    end

    # What Slack would show.
    def assert_preview(text) = assert_selector(".output-message-body", exact_text: text)

    def assert_only_new_pull_requests_pass = assert_selector(".flow-kinds", exact_text: "pull_request · opened passes")
end
