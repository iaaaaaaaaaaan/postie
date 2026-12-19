require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/slack_test_helper"

class ArrivalsTest < ApplicationSystemTestCase
  include DesignAudit, SlackTestHelper

  setup { @source = sources(:github) }
  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "what came in another way than a webhook with JSON #{label} meets the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      @source.update!(kind: "meta")
      @source.check_url
      @source.receive(Webhook.new(request_method: "GET", query_string: "hub.mode=subscribe"))
      @source.receive(Webhook.new(request_method: "HEAD"))
      visit source_path(@source)
      assert_text "Trello seems to check this URL."
      assert_design "source #{label}, with checks of its URL"

      body = URI.encode_www_form(AccountSid: "AC1", MessageSid: "SM#{"1" * 60}", From: "+14155550100", Body: "Is my order on its way? " * 10)
      _, repeat = Array.new(2) { @source.receive(Webhook.new(headers: { "content-type" => "application/x-www-form-urlencoded" }, body:)) }
      visit event_path(repeat)
      find("summary", text: "The body as it came").click
      assert_button "Send anyway"
      assert_design "event #{label}, a repeat that came as a form", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "a person sends a repeat anyway" do
    slack = start_slack
    connect @source, "#{slack.url}/services/deploys"
    _, repeat = Array.new(2) { @source.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => "72d3162e" }, body: "{}")) }

    sign_in_as users(:one)
    visit event_path(repeat)
    assert_text "No connection sent this event."
    click_on "Send anyway"

    assert_text "Sent event #{repeat.id} to 1 connection."
    assert_text "A person sent it anyway at"
    assert_no_button "Send anyway"
    assert_no_text "No connection sent this event."
  end

  test "a person makes a source the one whose check it refused" do
    @source.receive(Webhook.new(request_method: "HEAD"))
    sign_in_as users(:one)
    visit source_path(@source)

    click_on "Make it a Trello source"
    assert_text "Saved github."
    click_on "Send Trello's check"

    assert_text "Sent Trello's check. postie answered 200."
    assert_text "Trello: HEAD, answered 200"
  end
end
