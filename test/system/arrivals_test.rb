require "application_system_test_case"
require "test_helpers/design_audit"

class ArrivalsTest < ApplicationSystemTestCase
  include DesignAudit

  setup { @source = sources(:github) }
  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "what came in another way than a webhook with JSON #{label} meets the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)

      @source.update!(kind: "meta")
      @source.check_url
      @source.receive(Webhook.new(request_method: "GET", query_string: "hub.mode=subscribe"))
      @source.receive(Webhook.new(request_method: "HEAD"))
      visit source_path(@source)
      assert_text "Trello seems to check this URL."
      assert_design "source #{label}, with checks of its URL", lacking: [ "controls", "scroll regions" ]

      body = URI.encode_www_form(AccountSid: "AC1", MessageSid: "SM#{"1" * 60}", From: "+14155550100", Body: "Is my order on its way? " * 10)
      _, repeat = Array.new(2) { @source.receive(Webhook.new(headers: { "content-type" => "application/x-www-form-urlencoded" }, body:)) }
      visit event_path(repeat)
      find("summary", text: "The body as it came").click
      assert_button "Send anyway"
      assert_design "event #{label}, a repeat that came as a form", lacking: [ "controls", "scroll regions" ]
    end
  end
end
