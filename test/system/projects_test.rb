require "application_system_test_case"
require "test_helpers/delivery_test_helper"

class ProjectsTest < ApplicationSystemTestCase
  include DeliveryTestHelper

  setup { receive_event sources(:github), body: %({"type":"order.paid"}) }

  test "the owner makes a second project, and goes from one to the other in the navigation" do
    sign_in_as users(:one)
    click_on "Your account"
    click_on "New project"
    fill_in "Name", with: "Payments"
    click_on "Create project"
    assert_selector "h1", text: "What should postie listen to?"
    assert_title "The wire · Payments · Postie"

    find(".project-menu summary").click
    click_on "Main"
    assert_selector ".line", text: "order.paid"
    assert_title "The wire · Main · Postie"

    visit "/"
    assert_selector ".line", text: "order.paid"
  end

  test "a page of no project is around the one of the page before it, also when another tab is of another project" do
    payments = Project.create!(name: "Payments", users: [ users(:one) ])
    sign_in_as users(:one)
    visit wire_path
    execute_script "location.hash = 'events'"
    within_window(open_new_window) { visit wire_path(payments) }

    receive_event sources(:github), body: %({"type":"order.sent"})
    assert_selector ".line", text: "order.sent"
    assert_includes page.evaluate_script("document.cookie"), "project_id=#{payments.id}", "this page only looked again"

    click_on "Your account"
    assert_selector ".shell-project-name", text: "Main"
    visit "/"
    assert_current_path wire_path
  end

  test "an open page of somebody who is removed shows nothing of the project any more" do
    without_sso do
      sign_in_as users(:two)
      assert_selector ".line", text: "order.paid"

      users(:two).memberships.destroy_all # as when somebody else presses Remove

      assert_selector "h1", text: "You have no access yet"
      assert_no_selector ".line"
      # The page has a nonce of its own, so Chrome does not run its scripts, which run already.
      assert_equal 2, content_security_policy_violations.size
      click_on "Sign out"
      assert_selector "h1", text: "Sign in"
    end
  end

  test "a page that is not there keeps the navigation, and leads back" do
    sign_in_as users(:one)
    theirs = Project.create!(name: "Payments")
    visit source_path(1, project_id: theirs)

    assert_selector "h1", text: "There is nothing here"
    click_on "See the wire"
    assert_current_path wire_path
  end
end
