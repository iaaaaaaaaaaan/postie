require "application_system_test_case"
require "test_helpers/design_audit"

class DestinationsTest < ApplicationSystemTestCase
  include DesignAudit

  LONG_NAME = "billing" * 20
  LONG_URL = "https://hooks.slack.com/services/#{"a" * 200}"

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the destination screens #{label} meet the design criteria" do
      Destination.delete_all
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)

      visit destinations_path
      assert_emulated(scheme:, width:, touch:)
      assert_text "No destinations yet"
      assert_design "destinations #{label}, empty", lacking: [ "controls", "scroll regions" ]

      click_on "New destination"
      assert_selector "h1", text: "New destination"
      assert_design "new destination #{label}", lacking: [ "scroll regions" ]

      fill_in "Name", with: " "
      fill_in "Webhook URL", with: "https://example.com/#{"a" * 200}"
      click_on "Create destination"
      assert_selector ".field-error", count: 2
      assert_design "new destination #{label}, with errors", lacking: [ "scroll regions" ]

      fill_in "Name", with: LONG_NAME
      fill_in "Webhook URL", with: LONG_URL
      click_on "Create destination"
      assert_text "Created #{LONG_NAME}."
      assert_design "destinations #{label}, with a long name", lacking: [ "controls", "scroll regions" ]

      find(".list").click_on LONG_NAME
      assert_selector "h1", text: "Edit destination"
      assert_design "edit destination #{label}", lacking: [ "scroll regions" ]

      click_on "Delete"
      assert_selector "dialog"
      assert_design "edit destination #{label}, Delete dialog open", within: "dialog[open]", lacking: [ "scroll regions" ]
    end
  end

  test "a user creates a destination, changes it, and deletes it" do
    sign_in_as users(:one)
    click_on "Destinations"

    click_on "New destination"
    fill_in "Name", with: "alerts"
    fill_in "Webhook URL", with: LONG_URL
    click_on "Create destination"
    assert_text "Created alerts."

    click_on "alerts"
    assert_field "Webhook URL", with: "", placeholder: "Saved. Paste a new one to replace it."
    fill_in "Name", with: "incidents"
    click_on "Save"
    assert_text "Updated incidents."

    click_on "incidents"
    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete destination"
    assert_text "Deleted incidents."
    assert_no_link "incidents"
    assert_link "deploys"
  end
end
