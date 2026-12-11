require "application_system_test_case"
require "test_helpers/design_audit"

class SourcesTest < ApplicationSystemTestCase
  include DesignAudit

  LONG_NAME = "billing" * 20

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the source screens #{label} meet the design criteria" do
      Source.delete_all
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)

      visit sources_path
      assert_emulated(scheme:, width:, touch:)
      assert_text "No sources yet"
      assert_design "sources #{label}, empty", lacking: [ "controls", "scroll regions" ]

      click_on "New source"
      assert_selector "h1", text: "New source"
      assert_design "new source #{label}", lacking: [ "scroll regions" ]

      fill_in "Name", with: " "
      click_on "Create source"
      assert_selector ".field-error", count: 1
      assert_design "new source #{label}, with an error", lacking: [ "scroll regions" ]

      fill_in "Name", with: LONG_NAME
      click_on "Create source"
      assert_text "Created #{LONG_NAME}."
      assert_design "source #{label}, with a long name", lacking: [ "controls", "scroll regions" ]

      [ "Delete", "Replace URL" ].each do |button|
        click_on button
        assert_selector "dialog"
        assert_design "source #{label}, #{button} dialog open", within: "dialog[open]", lacking: [ "controls", "scroll regions" ]
        click_on "Cancel"
      end

      click_on "Rename"
      assert_selector "h1", text: "Rename source"
      assert_design "rename source #{label}", lacking: [ "scroll regions" ]

      visit sources_path
      assert_link LONG_NAME
      assert_design "sources #{label}, with a long name", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "a user creates a source, replaces its URL, renames it, and deletes it" do
    sign_in_as users(:one)
    click_on "Sources"

    click_on "New source"
    fill_in "Name", with: "gitlab"
    click_on "Create source"
    assert_text "Created gitlab."
    assert_selector "h1", text: "gitlab"

    old_url = find("code", text: "/hooks/").text
    click_on "Replace URL"
    click_on "Replace"
    assert_text "Replaced the URL of gitlab."
    assert_selector "code", text: "/hooks/"
    assert_no_text old_url

    click_on "Rename"
    fill_in "Name", with: "gitlab.com"
    click_on "Rename"
    assert_text "Renamed gitlab.com."
    assert_selector "h1", text: "gitlab.com"

    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete source"
    assert_text "Deleted gitlab.com."
    assert_no_link "gitlab.com"
  end
end
