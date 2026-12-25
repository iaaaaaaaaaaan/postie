require "application_system_test_case"
require "test_helpers/journey_test_helper"

# A person makes the message their own, and gets it from the next webhook on.
class ChangeMessageTest < ApplicationSystemTestCase
  include JourneyTestHelper

  setup do
    start_postie
    @slack = @postie.slack
    connect_stripe_to_slack "#{@slack.url}/services/billing"
    send_event "evt_2", "invoice.payment_failed", customer_email: "ben@example.com"
    assert_message "Stripe invoice.payment_failed · evt_2"
    send_event "evt_3", "customer.created", email: "cleo@example.com"
    assert_message "Stripe customer.created · evt_3"
    @postie.wait_a_day
  end

  test "an owner writes a message, lets only paid invoices through, and Slack gets what the editor showed" do
    visit "/"
    open_connection
    find(".editor-event", text: "invoice.paid").click
    assert_preview "Stripe invoice.paid · evt_1"

    find("[aria-label='Message text']:last-child").click
    send_keys(*[ :backspace ] * 12) # Two fields, and the text around them.
    send_keys "Invoice paid by "
    click_on "Add a field to the message"
    click_on "data.object.customer_email"
    assert_preview "Invoice paid by ada@example.com"

    click_on "Add a step here", match: :first
    click_on "Only continue if"
    click_on "+ Rule"
    find(".menu-item", text: /\Atype\b/).click # Other fields have the word in their name too.
    assert_only_paid_invoices_pass

    click_on "Connections"
    assert_selector "h1", text: "Connections"
    go_back
    assert_preview "Invoice paid by ada@example.com"
    assert_only_paid_invoices_pass

    click_on "Save"
    assert_text "Updated Stripe to billing."
    click_on "Stripe to billing"
    assert_preview "Invoice paid by ada@example.com"
    refresh
    assert_preview "Invoice paid by ada@example.com"
    assert_only_paid_invoices_pass

    send_event "evt_4", "invoice.paid", customer_email: "dan@example.com"
    assert_message "Invoice paid by dan@example.com"
    send_event "evt_5", "customer.created", email: "eve@example.com"
    assert_no_other_message

    click_on "The wire"
    assert_selector ".line", text: /evt_5.*Skipped/m
    assert_selector ".line", text: /evt_4.*Delivered/m
  end

  private
    def open_connection
      click_on "Connections"
      assert_selector "h1", text: "Connections" # The wire has a link of the same name.
      click_on "Stripe to billing"
    end

    # What Slack would show.
    def assert_preview(text) = assert_selector(".output-message-body", exact_text: text)

    def assert_only_paid_invoices_pass = assert_selector(".flow-kinds", exact_text: "invoice.paid passes")
end
