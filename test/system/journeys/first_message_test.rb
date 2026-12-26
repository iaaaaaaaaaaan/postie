require "application_system_test_case"
require "test_helpers/journey_test_helper"

# A person who has just installed postie gets to the first messages.
class FirstMessageTest < ApplicationSystemTestCase
  include JourneyTestHelper

  test "a new owner gets from an empty postie to messages in Slack" do
    sign_in
    assert_selector "h1", text: "What should postie listen to?"

    click_on "GitHub"
    assert_selector "h1", text: "Send a webhook here"
    webhook_url = find(".code-block", text: "/hooks/", match: :first).find("code").text
    take_a_moment
    execute_script "window.sameDocument = true"
    @github.add_webhook webhook_url, by: "ada"
    assert_selector "h1", text: "Where should it go?"
    assert_text "ping from GitHub is here"
    assert evaluate_script("window.sameDocument"), "The page moves on by itself, without a reload"

    click_on "Slack"
    fill_in "Name", with: "engineering"
    fill_in "Webhook URL", with: "#{@slack.url}/slow/2" # By its answer, the page is done reading itself after a load.
    click_on "Create destination"
    click_on "Create connection"
    assert_selector "h1", text: "Send the first message"
    assert_text "GitHub is connected to engineering"

    click_on "Send it now"
    assert_message "ada connected GitHub · acme/shop"
    assert_selector "h1", text: "engineering has your first message"

    @github.push "Round prices to the cent", by: "ben"
    assert_message "ben pushed to main: Round prices to the cent · acme/shop"
    assert_no_other_message
  end

  private
    # A person takes a moment here. A live page reads itself again a second after it loads, so what came before that would
    # show even if the stream brought nothing.
    def take_a_moment = sleep(3)
end
