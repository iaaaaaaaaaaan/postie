require "application_system_test_case"
require "test_helpers/design_audit"

class ConnectionsTest < ApplicationSystemTestCase
  include DesignAudit

  LONG_NAME = "billing" * 20

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the connection screens #{label} meet the design criteria" do
      sources(:github).update!(name: LONG_NAME)
      destinations(:deploys).update!(name: LONG_NAME)
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)

      visit connections_path
      assert_emulated(scheme:, width:, touch:)
      assert_text "No connections yet"
      assert_design "connections #{label}, empty", lacking: [ "controls", "scroll regions" ]

      click_on "New connection"
      assert_selector "h1", text: "New connection"
      assert_design "new connection #{label}", lacking: [ "scroll regions" ]

      select LONG_NAME, from: "Source"
      fill_in "Transform", with: "{ #{LONG_NAME}"
      click_on "Create connection"
      assert_selector ".field-error", count: 1
      assert_design "new connection #{label}, with an error", lacking: [ "scroll regions" ]

      fill_in "Transform", with: sending("#{LONG_NAME}\n" * 20).to_json
      click_on "Create connection"
      assert_text "Created #{LONG_NAME} to #{LONG_NAME}."
      assert_design "connections #{label}, with long names", lacking: [ "controls", "scroll regions" ]

      find(".list a").click
      assert_selector "h1", text: "Edit connection"
      assert_design "edit connection #{label}", lacking: [ "scroll regions" ]

      click_on "Delete"
      assert_selector "dialog"
      assert_design "edit connection #{label}, Delete dialog open", within: "dialog[open]", lacking: [ "scroll regions" ]

      Destination.destroy_all
      visit new_connection_path
      assert_text "No destinations yet"
      assert_design "new connection #{label}, without a destination", lacking: [ "controls", "scroll regions" ]

      Source.destroy_all
      visit new_connection_path
      assert_text "No sources yet"
      assert_design "new connection #{label}, without a source", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "a user creates a connection, changes it, and deletes it" do
    sign_in_as users(:one)
    click_on "Connections"

    click_on "New connection"
    select "shop", from: "Source"
    select "deploys", from: "Destination"
    fill_in "Transform", with: sending("Paid").to_json
    click_on "Create connection"
    assert_text "Created shop to deploys."

    click_on "shop to deploys"
    assert_field "Transform", with: JSON.pretty_generate(sending("Paid"))
    select "github", from: "Source"
    click_on "Save"
    assert_text "Updated github to deploys."

    click_on "github to deploys"
    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete connection"
    assert_text "Deleted github to deploys."
    assert_text "No connections yet"
  end
end
