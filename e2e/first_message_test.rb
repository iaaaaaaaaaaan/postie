require_relative "test_helper"

class FirstMessageTest < JourneyTest
  def test_a_new_owner_gets_from_an_empty_postie_to_messages_in_slack
    sign_in
    assert_selector "h1", text: "What should postie listen to?"

    click_on "Stripe"
    assert_selector "h1", text: "Send a webhook here"
    webhook_url = find(".code-block", text: "/hooks/", match: :first).find("code").text
    take_a_moment
    execute_script "window.sameDocument = true"
    send_webhook webhook_url, id: "evt_1", object: "event", type: "invoice.paid"
    assert_selector "h1", text: "Where should it go?"
    assert_text "invoice.paid from Stripe is here"
    assert evaluate_script("window.sameDocument"), "The page moves on by itself, without a reload"

    click_on "Slack"
    fill_in "Name", with: "billing"
    fill_in "Webhook URL", with: "#{@postie.slack.url}/slow/2" # By its answer, the page is done reading itself after a load.
    click_on "Create destination"
    click_on "Create connection"
    assert_selector "h1", text: "Send the first message"
    assert_text "Stripe is connected to billing"

    click_on "Send it now"
    assert_message "Stripe invoice.paid · evt_1"
    assert_selector "h1", text: "billing has your first message"

    send_webhook webhook_url, id: "evt_2", object: "event", type: "invoice.payment_failed"
    assert_message "Stripe invoice.payment_failed · evt_2"
    assert_no_other_message
  end
end
