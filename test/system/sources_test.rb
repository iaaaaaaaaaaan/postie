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
      assert_selector "h1", text: "Send a webhook here"
      click_on "Name, signature check and more"
      assert_selector "h1", text: LONG_NAME
      assert_design "source #{label}, with a long name", lacking: [ "scroll regions" ]

      find("summary", text: "Send a sample").click
      assert_selector "details[open]"
      assert_design "source #{label}, sample menu open", within: "details[open]", lacking: [ "scroll regions" ]
      click_on "A Stripe payment"
      assert_text "Sent a sample."

      [ "Delete", "Replace URL" ].each do |button|
        click_on button
        assert_selector "dialog"
        assert_design "source #{label}, #{button} dialog open", within: "dialog[open]"
        click_on "Cancel"
      end

      click_on "Edit"
      assert_selector "h1", text: "Edit source"
      assert_design "edit source #{label}", lacking: [ "scroll regions" ]

      visit sources_path
      assert_link LONG_NAME
      assert_design "sources #{label}, with a long name", lacking: [ "controls", "scroll regions" ]
    end
  end

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "a source that refuses requests #{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)
      source = sources(:github)

      visit source_path(source)
      select "GitHub", from: "Check each webhook"
      within(".panel", text: "Signature check") { click_on "Save" }
      assert_text "Signature checks turned on by one@example.com"
      find("summary", text: "The sender has a secret already").click
      assert_field "Secret of the sender"
      find("summary", text: "Replace the secret").click
      select "Works for 7 days more", from: "made_keep"
      click_on "Make a new secret"
      assert_text "Signing secret replaced by one@example.com"
      source.replace_token(keep: 7.days)
      visit source_path(source)
      find("summary", text: "Replace the secret").click
      find("summary", text: "The sender has a secret already").click
      assert_text "The old URL works until"
      assert_design "source #{label}, with a secret that postie made, and an old URL and secret"

      source.reload.update!(signature_check: "stripe")
      source.receive(Webhook.new(request_method: "PUT", query_string: LONG_NAME, headers: { "x-name" => LONG_NAME }, body: "\"#{LONG_NAME * 5}\""))
      5.times { source.receive(source.sample(source.sender)) }
      visit source_path(source)
      assert_text "postie has no secret yet."
      assert_design "source #{label}, without a secret"

      source.update!(signature_check: nil)
      visit source_path(source)
      assert_text "5 of 6 can come in now."
      within(".panel", text: "Refused requests") do
        all(".log-toggle").last.click
        scroll_to all(".log-toggle").last, align: :top
        assert_selector ".attributes"
      end
      assert_design "source #{label}, with requests that can come in, the last one open"

      click_on "All refused requests"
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
    select "Stripe", from: "Check each webhook"
    within(".panel", text: "Signature check") { click_on "Save" }
    assert_text "postie has no secret yet."

    fill_in "The endpoint's signing secret", with: "whsec_wrong"
    click_on "Save secret"
    assert_text "Signing secret saved by one@example.com"
    assert_no_text "postie has no secret yet."
    send_signed_webhook source, "whsec_right", type: "invoice.paid"
    page.refresh
    assert_text "1 request refused in the last 7 days."
    assert_text "None of them can come in now."

    fill_in "The endpoint's signing secret", with: "whsec_right"
    click_on "Save secret"
    assert_text "1 of 1 can come in now."
    page.refresh
    click_on "Let 1 in"
    assert_text "Let 1 request in, oldest first."
    assert_no_text "Refused requests"
    within(".panel", text: "Latest events") { find(".log-row a").click }
    assert_text(/Refused at [\d:.]+, then let in and stored at [\d:.]+\. The signature matched \(Stripe\)\./)
  end

  test "a user tries a signature check with samples" do
    sign_in_as users(:one)
    source = sources(:github)
    visit source_path(source)
    select "GitHub", from: "Check each webhook"
    within(".panel", text: "Signature check") { click_on "Save" }

    click_on "Send one with a wrong signature"
    assert_text "postie answered 401 and kept no event."
    assert_text "The signature did not match."

    click_on "Send a sample"
    assert_text "Sent a sample. It is event"
    within(".panel", text: "Latest events") { first(".log-row a").click }
    assert_text(/POST, no query\. Stored at [\d:.]+, then answered 202 at [\d:.]+\. The signature matched \(GitHub\)\./)
  end

  test "the first webhook names the first source, and a sample leaves it to that" do
    Source.delete_all
    sign_in_as users(:one)
    visit new_source_path
    click_on "Create source"
    click_on "Name, signature check and more"
    assert_selector "h1", text: "Webhooks"

    find("summary", text: "Send a sample").click
    click_on "A Shopify order"
    assert_text "Sent a sample. It is event"
    assert_selector "h1", text: "Webhooks"

    example = Source::Kind.find("shopify").sample
    Source.sole.receive(Webhook.new(headers: { "content-type" => "application/json", **example.headers }, body: example.body))
    refresh
    assert_selector "h1", text: "Shopify"
  end

  test "a user creates a source, replaces its URL, renames it, and deletes it" do
    sign_in_as users(:one)
    click_on "Sources"

    click_on "New source"
    fill_in "Name", with: "gitlab"
    select "Generic webhook", from: "What sends to it?"
    click_on "Create source"
    assert_text "Added by one@example.com"
    assert_selector "h1", text: "gitlab"

    old_url = find("code", text: "/hooks/").text
    click_on "Replace URL"
    assert_select "The old URL", selected: "Works for 1 day more"
    within("dialog[open]") { click_on "Replace" }
    assert_text "URL replaced by one@example.com"
    assert_selector "code", text: "/hooks/"
    assert_no_text old_url
    assert_text(/The old URL works until \d\d:\d\d on \w+ \d+\.\s+Nothing came by it yet\./)

    click_on "Stop it now"
    click_on "Stop it"
    assert_text "Old URL stopped by one@example.com"
    assert_no_text "The old URL works until"

    click_on "Edit"
    fill_in "Name", with: "gitlab.com"
    click_on "Save"
    assert_text "Renamed by one@example.com"
    assert_selector "h1", text: "gitlab.com"

    click_on "Delete"
    click_on "Cancel"
    click_on "Delete"
    click_on "Delete source"
    assert_text "Deleting gitlab.com. Undo takes that back."
    assert_selector ".going", text: "gitlab.com is deleted in"

    travel 31.seconds
    perform_enqueued_jobs only: DeletionJob
    refresh
    assert_no_link "gitlab.com"
  end

  private
    def send_signed_webhook(source, secret, **payload)
      body = { object: "event", **payload }.to_json
      signature = Source::Kind.find("stripe").signature.write(body, secret:)

      source.reload.receive(Webhook.new(headers: { "stripe-signature" => signature }, body:))
    end
end
