require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/live_page_test_helper"

class SourcesTest < ApplicationSystemTestCase
  include DesignAudit, LivePageTestHelper

  LONG_NAME = "billing" * 20

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the source screens #{label} meet the design criteria" do
      Source.delete_all
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      visit sources_path
      assert_selector "h1", text: "What should postie listen to?"
      assert_design "sources #{label}, empty"

      visit new_source_path
      assert_selector "h1", text: "New source"
      assert_design "new source #{label}"

      fill_in "Name", with: " "
      click_on "Create source"
      assert_selector ".field-error", count: 1
      assert_design "new source #{label}, with an error"

      fill_in "Name", with: LONG_NAME
      click_on "Create source"
      assert_selector "h1", text: "Send a webhook here"
      click_on "Name, signature check and more"
      assert_selector "h1", text: LONG_NAME
      assert_design "source #{label}, with a long name"

      find("summary", text: "Send a sample").click
      assert_selector "details[open]"
      assert_design "source #{label}, sample menu open", within: "details[open]"
      click_on "An Amazon SNS message"
      assert_text "Sent a sample."

      in_header_menu(width)
      [ "Delete", "Replace URL" ].each do |button|
        click_on button
        assert_selector "dialog"
        assert_design "source #{label}, #{button} dialog open", within: "dialog[open]"
        click_on "Cancel"
      end

      in_header_menu(width)
      click_on "Edit"
      assert_selector "h1", text: "Edit source"
      assert_design "edit source #{label}"

      visit sources_path
      assert_link LONG_NAME
      assert_design "sources #{label}, with a long name"
    end

    test "a source that refuses requests #{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      source = sources(:github)

      visit source_path(source)
      find("summary", exact_text: "Change").click
      select "Standard Webhooks", from: "Check each webhook"
      click_on "Save"
      assert_selector "#flash-notice", text: "postie checks signatures now.", visible: :all
      find("[aria-label='Replace the signing secret']").click
      select "Works for 7 days more", from: "The old secret"
      within("dialog[open]") { click_on "Replace" }
      assert_selector "#flash-notice", text: "Made a new secret.", visible: :all
      2.times { source.replace_token(keep: 7.days) }
      visit source_path(source)
      assert_text "Old URLs"
      find("summary", exact_text: "Change").click
      assert_field "Secret of the sender"
      assert_design "source #{label}, with a secret that postie made, and old URLs and an old secret"

      source.reload
      source.receive(Webhook.new(request_method: "PUT", query_string: LONG_NAME, headers: { "x-name" => LONG_NAME }, body: "\"#{LONG_NAME * 5}\""))
      5.times { source.receive(source.sample(source.sender, forged: true)) }
      source.update!(signature_check: nil)
      visit source_path(source)
      assert_text "5 of 6 can come in now."
      assert_design "source #{label}, with requests that can come in"

      click_on "See all 6"
      assert_selector "h1", text: "Refused requests of github"
      all(".log-toggle").last.click
      assert_text "x-name"
      assert_design "refused requests #{label}, row expanded"

      all(".log-row a").last.click
      assert_selector "h1", text: "Refused request #{source.refused_requests.minimum(:id)}"
      assert_design "refused request #{label}"

      RefusedRequest.delete_all
      visit source_refused_requests_path(source)
      assert_text "No refused requests"
      assert_design "refused requests #{label}, empty"

      checks = %w[ UnsubscribeConfirmation SubscriptionConfirmation ].map { |type| Webhook.new(headers: { "x-amz-sns-message-type" => type }, body: "{}") }
      source.receive(checks.last)
      visit source_path(source)
      assert_text "Amazon SNS seems to check this URL."
      assert_design "source #{label}, with a check of another sender"

      source.update!(kind: "sns")
      checks.each { source.receive(it) }
      visit source_path(source)
      assert_text "How Amazon SNS checks it, and 1 earlier check"
      assert_design "source #{label}, with checks of its URL"
    end
  end

  test "a wrong secret loses no webhook" do
    sign_in_as users(:one)
    source = sources(:shop)
    visit source_path(source)
    find("summary", exact_text: "Change").click
    select "GitHub", from: "Check each webhook"
    find("h1").click # What has the focus stays anyway.
    source.receive(Webhook.new(body: '{"note":"meanwhile"}'))
    assert_selector ".line", text: "meanwhile", wait: CATCH_UP
    click_on "Save"
    assert_selector "#flash-notice", text: "postie checks signatures now.", visible: :all

    find("summary", exact_text: "Change").click
    fill_in "Secret of the sender", with: "wrong"
    click_on "Save secret"
    assert_selector "#flash-notice", text: "Saved the secret.", visible: :all
    source.reload.receive(Source::GithubSignature.sign(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"), "right"))
    assert_text "1 in the last 7 days"
    assert_text "It cannot come in now."

    find("summary", exact_text: "Change").click
    fill_in "Secret of the sender", with: "right"
    click_on "Save secret"
    assert_text "1 of 1 can come in now."
    page.refresh
    click_on "Let 1 in"
    assert_text "Let 1 request in, oldest first."
    assert_no_text "Refused requests"
    find(".line", text: "push").click
    assert_text(/Refused at [\d:.]+, then let in and stored at [\d:.]+\. The signature matched \(GitHub\)\./)
  end

  test "a person replaces the URL of a source, and stops the old one" do
    sign_in_as users(:one)
    visit source_path(sources(:github))

    old_url = find("code", text: "/hooks/").text
    click_on "Replace URL"
    assert_select "The old URL", selected: "Works for 1 day more"
    within("dialog[open]") { click_on "Replace" }
    assert_selector "#flash-notice", text: "Replaced the URL of github.", visible: :all
    assert_selector "code", text: "/hooks/"
    assert_no_text old_url
    assert_text(/Old URL\s+Quiet\s+Works until \d\d:\d\d on \w+ \d+\. Nothing came by it yet\./)

    find("summary", text: "More for the old URL").click
    click_on "Stop it now"
    click_on "Stop it"
    assert_selector "#flash-notice", text: "The old URL stopped working.", visible: :all
    assert_no_text "Works until"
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
end
