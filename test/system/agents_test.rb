require "application_system_test_case"
require "test_helpers/agent_test_helper"
require "test_helpers/design_audit"

class AgentsTest < ApplicationSystemTestCase
  include AgentTestHelper
  include DesignAudit

  teardown { stop_emulating }

  test "a person makes an agent, gives it its token, and decides what it asks for" do
    endpoint = start_agent_endpoint
    sign_in_as users(:one)

    visit new_destination_path
    click_on "AI agent"
    fill_in "Name", with: "Triage agent"
    fill_in "Acts as", with: "octocat"
    click_on "Create destination"
    assert_text "Copy the token now."
    token = find("code", text: /\Apmcp_/).text
    visit current_path
    assert_text "postie showed the token once"
    assert_no_text "pmcp_"

    agent = Destination::Agent.signed_in_with(token)
    subscription = subscription_of(agent, "#{endpoint.url}/hooks", approved: false)
    receive n: 1
    visit destinations_path
    assert_text "1 subscription to approve"
    click_on "Triage agent"
    assert_text "#{endpoint.url}/hooks"
    click_on "Approve and send 1"
    assert_text "Approved github to Triage agent. 1 event goes out now, oldest first."
    assert subscription.reload.approved?

    select "20", from: "Most events an hour"
    find("[aria-label='Save the most events an hour for github to Triage agent']").click
    assert_text "Triage agent takes 20 events an hour from github now."
    visit current_path
    assert_select "Most events an hour", selected: "20"

    click_on "Refuse"
    click_on "Refuse subscription"
    assert_text "Refused github to Triage agent."
    find("[aria-label='Delete github to Triage agent']").click
    assert_text "No subscriptions yet"
  end

  test "the editor shows what an agent gets, sends it as a test, and keeps its own doing from it" do
    endpoint = start_agent_endpoint
    subscription = subscription_of(create_agent(acts_as: "octocat"), "#{endpoint.url}/hooks")
    sources(:github).events.create!(headers: {}, body: { sender: { login: "octocat" } }.to_json)
    sign_in_as users(:one)

    visit edit_connection_path(subscription.connection)
    assert_text "octocat caused this event, and that is Release bot itself."
    find(".editor-event", text: "##{events(:push).id}").click
    assert_text "webhook-signature"
    assert_text "postie-event-#{events(:push).id}"
    click_on "Send test"
    assert_text "The agent answered 204 No Content."
    assert_equal events(:push).payload, JSON.parse(endpoint.requests.pop(true).body)["data"]
  end

  %w[ light dark ].product([ 320, 1440 ]).each do |scheme, width|
    test "the page of an agent in #{scheme} at #{width}px meets the design criteria" do
      agent = create_agent(name: "billing" * 20, acts_as: "octocat")
      subscription_of(agent, "https://agent.example.com/#{"a" * 200}?key=1", approved: false)
      subscription_of(agent, "https://agent.example.com/hooks", source: sources(:shop)).change_cap(10)
      subscription_of(agent, "https://agent.example.com/refused").refuse(users(:one))
      subscription_of(agent, "https://agent.example.com/ended").unsubscribe
      receive n: 1
      emulate(scheme:, width:, touch: false)
      sign_in_as users(:one)

      visit destinations_path
      assert_text "1 subscription to approve"
      assert_design "destinations with an agent in #{scheme} at #{width}px", lacking: [ "controls", "scroll regions" ]

      visit edit_destination_path(agent)
      assert_text "Waits for approval · 1 held"
      assert_design "an agent in #{scheme} at #{width}px", lacking: [ "scroll regions" ]

      click_on "Refuse", match: :first
      assert_selector "dialog"
      assert_design "refuse a subscription in #{scheme} at #{width}px", within: "dialog[open]", lacking: [ "scroll regions" ]
      click_on "Cancel"

      click_on "Replace access token"
      click_on "Replace"
      assert_text "Copy the token now."
      assert_design "a new token in #{scheme} at #{width}px", lacking: [ "scroll regions" ]
    end
  end
end
