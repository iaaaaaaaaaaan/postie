require_relative "test_helper"
require_relative "seeds"

class ChangeMessageTest < JourneyTest
  FIRST_MESSAGE = "Stripe customer.created · evt_3"
  OWN_MESSAGE = "Invoice paid by ada@example.com"

  def setup
    super
    @postie.seed "stripe_to_slack"
  end

  def test_an_owner_writes_their_own_message_and_lets_only_paid_invoices_through
    sign_in
    open_editor
    open_event "invoice.paid"
    assert_preview "Stripe invoice.paid · evt_1"

    write_own_message
    assert_preview OWN_MESSAGE
    let_only_paid_invoices_through
    save

    send_paid_invoice "evt_4"
    assert_message "Invoice paid by dan@example.com"
    send_new_customer "evt_5"
    assert_no_other_message

    click_on "The wire"
    within(".line", text: "evt_5") { assert_text "Skipped" }
    open_editor
    assert_skipped "customer.created"
    open_event "invoice.paid"
    assert_preview "Invoice paid by dan@example.com"
  end

  def test_an_unsaved_message_is_there_after_the_wire_and_back
    sign_in
    open_editor
    change_message
    click_on "The wire"
    assert_selector "h1", text: "The wire"
    go_back
    assert_in_editor OWN_MESSAGE, after: "the wire and Back"

    save
    send_paid_invoice "evt_4"
    assert_message "Invoice paid by dan@example.com"
  end

  def test_an_unsaved_message_is_gone_after_the_wire_and_the_link_to_the_editor
    sign_in
    open_editor
    change_message
    click_on "The wire"
    assert_selector "h1", text: "The wire"
    open_editor
    assert_in_editor FIRST_MESSAGE, after: "the wire and the link to the editor"

    send_paid_invoice "evt_4"
    assert_message "Stripe invoice.paid · evt_4"
  end

  def test_an_unsaved_message_is_gone_after_a_reload_and_after_another_site
    sign_in
    open_editor
    change_message
    assert_no_question_before_leaving
    refresh
    assert_in_editor FIRST_MESSAGE, after: "a reload"

    change_message
    visit "about:blank"
    go_back
    assert_in_editor FIRST_MESSAGE, after: "another site and Back"
    send_paid_invoice "evt_4"
    assert_message "Stripe invoice.paid · evt_4"

    change_message
    save
    send_paid_invoice "evt_5"
    assert_message "Invoice paid by dan@example.com"
  end

  def test_the_saved_message_is_there_on_every_way_back
    sign_in
    open_editor
    change_message
    find_button("Save").double_click
    assert_saved
    go_back
    assert_in_editor OWN_MESSAGE, after: "Save and Back"
    refresh
    assert_in_editor OWN_MESSAGE, after: "Save, Back and a reload"

    go_back
    assert_selector "h1", text: "Connections"
    go_back
    assert_selector "h1", text: "The wire"
    go_forward
    assert_selector "h1", text: "Connections"
    go_forward
    assert_in_editor OWN_MESSAGE, after: "Back to the wire and Forward"

    send_paid_invoice "evt_4"
    assert_message "Invoice paid by dan@example.com"
    assert_no_other_message
  end

  private
    def open_editor
      click_on "Connections"
      click_on "Stripe to billing"
    end

    def change_message
      open_event "invoice.paid"
      write_own_message
      let_only_paid_invoices_through
    end

    def write_own_message
      find("[aria-label='Message text']:last-child").click
      send_keys(*[ :backspace ] * 12) # Two fields, and the text around them.
      send_keys "Invoice paid by "
      click_on "Add a field to the message"
      click_on "data.object.customer_email"
    end

    def let_only_paid_invoices_through
      click_on "Add a step here", match: :first
      click_on "Only continue if"
      click_on "+ Rule"
      find(".editor-menu-row", text: /\Atype\b/).click # Other fields have the word in their name too.
      assert_only_paid_invoices_pass
    end

    # What the editor says of the recent events, the newest first.
    def open_event(name) = find(".editor-event", text: name, match: :first).click
    def assert_only_paid_invoices_pass = assert_selector(".output-summary", exact_text: "1 send 2 skip 0 error", normalize_ws: true)
    def assert_preview(text) = assert_selector(".output-message-body", exact_text: text)
    def assert_skipped(event) = assert_selector(".output-status", text: /\ASkip · #{event} #\d+ Skipped at Only continue if: the event does not match its rules, so postie sends nothing\.\z/, normalize_ws: true)

    # The message where the person writes it, with the values of the newest event that it goes out for. While a page is on
    # its way, Turbo shows how it was before, for a moment.
    def assert_in_editor(message, after:)
      assert_selector "html:not([data-turbo-preview]) .flow-text", exact_text: message, normalize_ws: true
    rescue Capybara::ExpectationNotMet => error
      flunk "After #{after}: #{error.message}"
    end

    # The driver answers such a question by itself, so it would never show here.
    def assert_no_question_before_leaving
      assert evaluate_script("dispatchEvent(new Event('beforeunload', { cancelable: true }))"), "postie asks before the person leaves"
    end

    def save
      click_on "Save"
      assert_saved
    end

    def assert_saved = assert_text("Message changed by #{Postie::OWNER_EMAIL}")

    def send_paid_invoice(id) = send_event(id, "invoice.paid", customer_email: "dan@example.com")
    def send_new_customer(id) = send_event(id, "customer.created", email: "eve@example.com")
    def send_event(id, type, **object) = send_webhook("#{@postie.url}/hooks/stripe", id:, object: "event", type:, data: { object: })
end
