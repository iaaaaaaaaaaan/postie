require "application_system_test_case"
require "test_helpers/design_audit"

class DestinationsTest < ApplicationSystemTestCase
  include DesignAudit

  LONG_NAME = "billing" * 20
  LONG_URL = "https://hooks.slack.com/services/#{"a" * 200}"

  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the destination screens #{label} meet the design criteria" do
      Destination.delete_all
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit destinations_path
      assert_selector "h1", text: "Where should postie send?"
      assert_design "destinations #{label}, empty", lacking: [ "controls", "scroll regions" ]

      click_on "Slack"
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
      visit destinations_path
      assert_design "destinations #{label}, with a long name", lacking: [ "controls", "scroll regions" ]

      find(".list").click_on LONG_NAME
      assert_selector "h1", text: LONG_NAME
      assert_design "edit destination #{label}", lacking: [ "scroll regions" ]

      click_on "Delete"
      assert_selector "dialog"
      assert_design "edit destination #{label}, Delete dialog open", within: "dialog[open]", lacking: [ "scroll regions" ]
    end

    test "the screens of an HTTP endpoint #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit new_destination_path
      select "HTTP endpoint", from: "Where it sends"
      assert_field "Endpoint URL"
      select "A header of its own", from: "Sign in"
      fill_in "Name", with: LONG_NAME
      fill_in "Endpoint URL", with: "https://api.example.com/#{"a" * 200}"
      fill_in "Header name", with: "x api key"
      fill_in "Header value", with: "secret"
      click_on "Create destination"
      assert_selector ".field-error", count: 1
      assert_design "new endpoint #{label}, with an error", lacking: [ "scroll regions" ]

      fill_in "Header name", with: "x-api-key"
      fill_in "Header value", with: "secret"
      click_on "Create destination"
      assert_text "Created #{LONG_NAME}."
      find("summary", text: "How the endpoint checks a request").click
      assert_text "a retry keeps its id"
      assert_design "edit endpoint #{label}", lacking: [ "scroll regions" ]

      find("[aria-label='Replace the signing secret']").click
      assert_selector "dialog[open]"
      assert_design "edit endpoint #{label}, Replace dialog open", within: "dialog[open]", lacking: [ "scroll regions" ]
    end
  end

  test "a user creates an endpoint, changes how postie signs in, and replaces its signing secret" do
    Destination.delete_all
    sign_in_as users(:one)
    visit new_destination_path

    assert_field "Name", with: "Slack"
    select "S3 bucket", from: "Where it sends"
    assert_field "Bucket URL"
    assert_field "Name", with: "S3 bucket"
    fill_in "Name", with: "billing"

    execute_script "addEventListener('turbo:before-fetch-request', ({ detail }) => { detail.url.pathname = '/500.html' }, { once: true })"
    select "HTTP endpoint", from: "Where it sends"
    assert_text "postie did not answer. Try again."
    assert_select "Where it sends", selected: "S3 bucket"
    assert_field "Bucket URL"

    select "HTTP endpoint", from: "Where it sends"
    assert_field "Endpoint URL"
    assert_no_text "postie did not answer."
    assert_no_field "Token"
    assert_field "Name", with: "billing"
    assert_equal "kind", evaluate_script("document.activeElement.id")
    fill_in "Endpoint URL", with: "https://api.example.com/hooks"
    execute_script "arguments[0].value = 's3'", find_field("Where it sends") # as one that a person picked, and left before its fields came
    click_on "Users"
    assert_selector "h1", text: "Users"
    page.go_back
    assert_select "Where it sends", selected: "HTTP endpoint"
    assert_field "Endpoint URL", with: "https://api.example.com/hooks"
    assert_field "Name", with: "billing"
    assert_current_path new_destination_path(kind: "http")

    select "Bearer token", from: "Sign in"
    fill_in "Token", with: "a-secret"
    page.driver.browser.action.move_to(find_button("Create destination").native).click.perform
    assert_text "Created billing."
    page.driver.browser.action.click.perform
    assert_no_selector "dialog[open]"

    destination = Destination::Http.find_by!(name: "billing")
    secret = destination.signing_secret
    assert_selector "code", text: secret
    assert_field "Token", with: "", placeholder: "Saved. Paste to replace it."

    select "User and password", from: "Sign in"
    assert_no_field "Token"
    fill_in "User", with: "postie"
    fill_in "Password", with: "another-secret"
    click_on "Save"
    assert_text "Updated billing."
    assert_equal [ "basic", "postie", "another-secret", nil ], destination.reload.then { [ it.sign_in, it.user, it.password, it.token ] }
    assert_equal secret, destination.signing_secret

    click_on "billing"
    find("[aria-label='Replace the signing secret']").click
    click_on "Cancel"
    assert_selector "code", text: secret
    find("[aria-label='Replace the signing secret']").click
    within("dialog") { click_on "Replace" }
    assert_text(/Signing secret replaced .+ by one@example\.com/)
    assert_no_selector "code", text: secret
    assert_selector "code", text: destination.reload.signing_secret
  end

  test "a user creates a destination, changes it, and deletes it" do
    sign_in_as users(:one)
    click_on "Destinations"

    click_on "New destination"
    fill_in "Name", with: "alerts"
    fill_in "Webhook URL", with: LONG_URL
    click_on "Create destination"
    assert_text "Created alerts."

    visit destinations_path
    click_on "alerts"
    assert_field "Webhook URL", with: "", placeholder: "Saved. Paste to replace it."
    fill_in "Name", with: "incidents"
    click_on "Save"
    assert_text "Updated incidents."

    click_on "incidents"
    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete destination"
    assert_selector "#flash-notice", text: "Deleting incidents."
    assert_selector ".going", text: "incidents is deleted in"

    travel 31.seconds
    perform_enqueued_jobs only: DeletionJob
    refresh
    assert_no_link "incidents"
    assert_link "deploys"
  end
end
