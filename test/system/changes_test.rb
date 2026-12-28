require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class ChangesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

  LONG_NAME = "billing" * 20

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the changes #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      Change.delete_all

      visit changes_path
      assert_selector "h1", text: "No change yet"
      assert_design "changes #{label}, empty"

      source, destination = sources(:github), Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
      connection = Connection.create!(source:, destination:, transform: Transform.starter("http"))
      source.update!(name: LONG_NAME)
      destination.update!(name: LONG_NAME, url: "https://api.example.com/#{"orders/" * 30}", sign_in: "bearer", token: "a-token")
      users(:two).deactivate
      Change.last.undo
      connection.delete_later
      Connection.create!(source:, destination: destinations(:deploys), transform: sending("Hello"))
      source.delete_later

      visit changes_path
      assert_selector ".change", count: 7
      assert_design "changes #{label}"

      visit owner_changes_path
      assert_selector ".change", count: 2
      assert_design "changes of the owner #{label}"

      visit edit_destination_path(destination)
      click_on "Delete"
      click_on "Delete destination"
      assert_selector "#flash-notice button", text: "Undo"
      assert_design "the notice of a deletion #{label}"
    end
  end

  test "a person finds out who changed a source, and takes it back" do
    Current.set(actor: users(:two)) { sources(:github).update!(name: "GitHub main") }
    destinations(:deploys).update!(name: "releases")
    sign_in_as users(:one)

    click_on "Sources"
    assert_selector "h1", text: "Sources"
    click_on "GitHub main"
    find("a", text: /\ALast change .+ by two@example\.com\z/).click
    assert_selector "h1", text: "Changes"
    assert_equal "GitHub main", find("#at").find("option:checked").text
    assert_selector ".change", count: 1

    find("#at").select "Anywhere"
    assert_selector ".change", count: 2
    assert_equal "at", page.evaluate_script("document.activeElement.id")
    find("#by").select "two@example.com"
    assert_selector ".change", count: 1
    find("button[aria-label='Undo: two@example.com renamed GitHub main']").click
    assert_selector "#flash-notice", text: "Undid “two@example.com renamed GitHub main”."
    assert_no_button "Undo"

    find("#by").select "Anyone"
    assert_selector ".change", text: "one@example.com renamed github\nGitHub main github\nUndo"
    click_on "Sources"
    assert_link "github"
    assert_no_link "GitHub main"
  end

  test "what a person deletes leaves the open pages of everybody at once, and anybody brings it back while there is time" do
    connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("A push"))
    sign_in_as users(:one)
    colleague = open_new_window
    within_window(colleague) { visit connections_path }

    visit edit_connection_path(connection)
    click_on "Delete"
    click_on "Delete connection"
    assert_selector "#flash-notice", text: "Deleted github to deploys."
    assert_no_link "github to deploys"
    within_window(colleague) { assert_no_link "github to deploys" }

    click_on "Undo"
    assert_selector "#flash-notice", text: "github to deploys stays, and lost nothing."
    assert_link "github to deploys"
    within_window(colleague) { assert_link "github to deploys" }

    within_window(colleague) { visit source_path(sources(:github)) }
    delete_source
    assert_no_link "github"
    within_window colleague do
      assert_selector "#flash-info", text: "This source is deleted."
      click_on "Undo"
      assert_selector ".change", text: "one@example.com restored the source github"
      assert_no_selector "#flash-info"
    end
    assert_link "github"

    delete_source
    sources(:github).update_columns(deletes_at: 1.second.ago)
    click_on "Undo"
    assert_selector "#flash-alert", text: "It is too late. github is deleted."
    assert_no_selector "#flash-notice"
  end

  private
    def delete_source
      visit source_path(sources(:github))
      click_on "Delete"
      click_on "Delete source"
      assert_selector "#flash-notice", text: "Deleted github."
    end
end
