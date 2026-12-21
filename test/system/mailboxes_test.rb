require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/mail_test_helper"

class MailboxesTest < ApplicationSystemTestCase
  include DesignAudit, MailTestHelper

  teardown do
    stop_emulating
    Rails.configuration.x.inbound_mail.domain = "in.example.com"
  end

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the screens of a source that gets mail #{label} meet the design criteria" do
      Event.delete_all
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      visit new_source_path
      click_on "By mail"
      assert_button "Get an address"
      assert_design "new mail source #{label}", lacking: [ "scroll regions" ]

      fill_in "Name", with: ("Every device alert of the shop and of its warehouse " * 3).first(150)
      click_on "Get an address"
      assert_text "Send a mail here"
      assert_design "wire before the first mail #{label}", lacking: [ "controls", "scroll regions" ]

      source = Source.order(:id).last
      click_on "Address, refused mails and more"
      assert_text "No mail yet"
      assert_design "mail source #{label}", lacking: [ "controls", "scroll regions" ]

      receive(source, "The disk of db-1 is full. " * 5, Subject: "Every disk of the shop and of its warehouse " * 3)
      receive(source, "I am away.", "Auto-Submitted": "auto-replied")
      visit root_path
      assert_text "1 mail refused at"
      assert_design "wire with a mail #{label}", lacking: [ "scroll regions" ]

      visit source_path(source)
      assert_text "1 mail refused"
      click_on "Replace address"
      assert_text "Give the new address"
      assert_design "mail source #{label}, Replace dialog open", within: "dialog[open]"

      within("dialog") { click_on "Replace" }
      assert_text "The old one works for 1 day more."
      assert_design "mail source #{label}, with an old address and a refused mail", lacking: [ "controls" ]

      Rails.configuration.x.inbound_mail.domain = nil
      refresh
      assert_text "postie gets no mail yet."
      assert_design "mail source #{label}, while postie gets no mail", lacking: [ "controls" ]
    end
  end

  test "a person makes a source by mail, sees the first mail, and connects the source" do
    sign_in_as users(:one)
    visit new_mailbox_path
    fill_in "Name", with: "Device alerts"
    click_on "Get an address"
    assert_text "Send a mail to the address from your own mailbox"
    source = Source.find_by!(name: "Device alerts")

    visit new_connection_path
    select "Device alerts", from: "Source"
    assert_text "Send a mail to the address of Device alerts"
    assert_text source.mail_address
    assert_no_text "Webhook URL"
    assert_selector ".flow-node", text: "On mail"

    Rails.configuration.x.inbound_mail.domain = nil
    visit new_connection_path
    select "Device alerts", from: "Source"
    assert_text "postie gets no mail yet. Send a sample from the page of Device alerts."
    Rails.configuration.x.inbound_mail.domain = "in.example.com"

    InboundMail.receive(mail_to(source, "The disk is full.", Subject: "Disk of db-1"))
    visit source_path(source)
    assert_text "Works"

    visit new_connection_path
    select "Device alerts", from: "Source"
    assert_selector ".editor-event", text: "Disk of db-1"
    click_on "Create connection"
    assert_text "Created Device alerts to deploys."

    event = InboundMail.receive(mail_to(source, "It is full again.", Subject: "Disk of db-1", "Message-ID": "<2@example.com>")).sole
    message = Transform.run(Connection.last.transform, event.envelope, "slack").payload["text"]
    assert_equal "Disk of db-1 · from ada@example.com\nIt is full again.", message
  end
end
