require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class SourcesTest < ApplicationSystemTestCase
  include DesignAudit, LivePageTestHelper

  LONG_NAME = "billing" * 20

  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the source screens #{label} meet the design criteria" do
      Source.delete_all
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit sources_path
      assert_selector "h1", text: "What should postie listen to?"
      assert_design "sources #{label}, empty", lacking: [ "controls", "scroll regions" ]

      visit new_source_path
      assert_selector "h1", text: "New source"
      assert_design "new source #{label}", lacking: [ "scroll regions" ]

      fill_in "Name", with: " "
      click_on "Create source"
      assert_selector ".field-error", count: 1
      assert_design "new source #{label}, with an error", lacking: [ "scroll regions" ]

      fill_in "Name", with: LONG_NAME
      click_on "Create source"
      assert_selector "h1", text: "Send a webhook here"
      click_on "Name, signature check and more"
      assert_selector "h1", text: LONG_NAME
      assert_design "source #{label}, with a long name", lacking: [ "controls", "scroll regions" ]

      find("summary", text: "Send a sample").click
      assert_selector "details[open]"
      assert_design "source #{label}, sample menu open", within: "details[open]", lacking: [ "controls", "scroll regions" ]
      click_on "A Stripe payment"
      assert_text "Sent a sample."

      in_header_menu(width)
      { "Delete" => [ "controls", "scroll regions" ], "Replace URL" => [ "scroll regions" ] }.each do |button, lacking|
        click_on button
        assert_selector "dialog"
        assert_design "source #{label}, #{button} dialog open", within: "dialog[open]", lacking: lacking
        click_on "Cancel"
      end

      in_header_menu(width)
      click_on "Edit"
      assert_selector "h1", text: "Edit source"
      assert_design "edit source #{label}", lacking: [ "scroll regions" ]

      visit sources_path
      assert_link LONG_NAME
      assert_design "sources #{label}, with a long name", lacking: [ "controls", "scroll regions" ]
    end

    test "a source that refuses requests #{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      source = sources(:github)

      visit source_path(source)
      find("summary", exact_text: "Change").click
      select "GitHub", from: "Check each webhook"
      click_on "Save"
      assert_text(/Signature checks turned on .+ by one@example\.com/)
      find("[aria-label='Replace the signing secret']").click
      select "Works for 7 days more", from: "The old secret"
      within("dialog[open]") { click_on "Replace" }
      assert_text(/Signing secret replaced .+ by one@example\.com/)
      2.times { source.replace_token(keep: 7.days) }
      visit source_path(source)
      assert_text "Old URLs"
      find("summary", exact_text: "Change").click
      assert_field "Secret of the sender"
      assert_design "source #{label}, with a secret that postie made, and old URLs and an old secret", lacking: [ "scroll regions" ]

      source.reload.update!(signature_check: "stripe")
      source.receive(Webhook.new(request_method: "PUT", query_string: LONG_NAME, headers: { "x-name" => LONG_NAME }, body: "\"#{LONG_NAME * 5}\""))
      5.times { source.receive(source.sample(source.sender)) }
      visit source_path(source)
      assert_text "Needs a secret"
      assert_design "source #{label}, without a secret", lacking: [ "scroll regions" ]

      source.update!(signature_check: nil)
      visit source_path(source)
      assert_text "5 of 6 can come in now."
      assert_design "source #{label}, with requests that can come in", lacking: [ "controls", "scroll regions" ]

      click_on "See all 6"
      assert_selector "h1", text: "Refused requests of github"
      all(".log-toggle").last.click
      assert_text "x-name"
      assert_design "refused requests #{label}, row expanded", lacking: [ "controls" ]

      all(".log-row a").last.click
      assert_selector "h1", text: "Refused request #{source.refused_requests.minimum(:id)}"
      assert_design "refused request #{label}", lacking: [ "controls", "scroll regions" ]

      RefusedRequest.delete_all
      visit source_refused_requests_path(source)
      assert_text "No refused requests"
      assert_design "refused requests #{label}, empty", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "a wrong secret loses no webhook" do
    sign_in_as users(:one)
    source = sources(:shop)
    visit source_path(source)
    find("summary", exact_text: "Change").click
    select "Stripe", from: "Check each webhook"
    find("h1").click # What has the focus stays anyway.
    source.receive(Webhook.new(body: '{"note":"meanwhile"}'))
    assert_selector ".line", text: "meanwhile", wait: CATCH_UP
    click_on "Save"
    assert_text "Needs a secret"

    fill_in "The endpoint's signing secret", with: "whsec_wrong"
    click_on "Save secret"
    assert_text(/Signing secret saved .+ by one@example\.com/)
    assert_no_text "Needs a secret"
    send_signed_webhook source, "whsec_right", type: "invoice.paid"
    assert_text "1 in the last 7 days"
    assert_text "It cannot come in now."

    find("summary", exact_text: "Change").click
    fill_in "The endpoint's signing secret", with: "whsec_right"
    click_on "Save secret"
    assert_text "1 of 1 can come in now."
    page.refresh
    click_on "Let 1 in"
    assert_text "Let 1 request in, oldest first."
    assert_no_text "Refused requests"
    find(".line", text: "invoice.paid").click
    assert_text(/Refused at [\d:.]+, then let in and stored at [\d:.]+\. The signature matched \(Stripe\)\./)
  end

  test "a user creates a source, replaces its URL, renames it, and deletes it" do
    sign_in_as users(:one)
    click_on "Sources"

    click_on "New source"
    fill_in "Name", with: "gitlab"
    select "Generic webhook", from: "What sends to it?"
    click_on "Create source"
    assert_text(/Added .+ by one@example\.com/)
    assert_selector "h1", text: "gitlab"

    old_url = find("code", text: "/hooks/").text
    click_on "Replace URL"
    assert_select "The old URL", selected: "Works for 1 day more"
    within("dialog[open]") { click_on "Replace" }
    assert_text(/URL replaced .+ by one@example\.com/)
    assert_selector "code", text: "/hooks/"
    assert_no_text old_url
    assert_text(/Old URL\s+Quiet\s+Works until \d\d:\d\d on \w+ \d+\. Nothing came by it yet\./)

    find("summary", text: "More for the old URL").click
    click_on "Stop it now"
    click_on "Stop it"
    assert_text(/Old URL stopped .+ by one@example\.com/)
    assert_no_text "Works until"

    click_on "Edit"
    fill_in "Name", with: "gitlab.com"
    click_on "Save"
    assert_text(/Renamed .+ by one@example\.com/)
    assert_selector "h1", text: "gitlab.com"

    page.execute_script <<~JS, find_button("Delete")
      addEventListener("turbo:before-fetch-request", () => arguments[0].click(), { once: true })
      addEventListener("turbo:load", () => document.title = "Read again", { once: true })
    JS
    Source.find_by!(name: "gitlab.com").receive(Webhook.new(body: '{"note":"meanwhile"}'))
    assert_title "Read again", wait: CATCH_UP
    assert_selector "dialog[open]", text: "Delete gitlab.com?"
    click_on "Cancel"
    assert_selector ".line", text: "meanwhile", wait: CATCH_UP
    click_on "Delete"
    click_on "Delete source"
    assert_selector "#flash-notice", text: "Deleting gitlab.com."
    assert_selector ".going", text: "gitlab.com is deleted in"

    travel 31.seconds
    perform_enqueued_jobs only: DeletionJob
    refresh
    assert_no_link "gitlab.com"
  end

  test "an expanded row loads its request, its links leave the row, and after the session ended it leads there by way of the sign-in" do
    source = sources(:github)
    source.receive(Webhook.new(headers: { "x-name" => "ada" }, body: "hello"))
    sign_in_as users(:one)
    visit source_refused_requests_path(source)
    assert_no_text "x-name"

    find(".log-toggle[aria-expanded=false]").click
    within(".log-details") { assert_text("x-name") && click_on("github") }
    assert_current_path source_path(source)

    visit source_refused_requests_path(source)
    Session.destroy_all
    find(".log-toggle[aria-expanded=false]").click
    assert_current_path new_session_path
    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in"
    assert_current_path source_refused_request_path(source, source.refused_requests.sole)
    assert_text "x-name"
  end

  private
    # On a phone, what else there is to do stands behind the dots.
    def in_header_menu(width)
      find(".page-header summary", text: "More for").click if width < 768
    end

    def send_signed_webhook(source, secret, **payload)
      body = { object: "event", **payload }.to_json
      signature = Source::Kind.find("stripe").signature.write(body, secret:)

      source.reload.receive(Webhook.new(headers: { "stripe-signature" => signature }, body:))
    end
end
