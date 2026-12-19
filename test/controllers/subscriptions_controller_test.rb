require "test_helper"
require "test_helpers/agent_test_helper"

class SubscriptionsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include AgentTestHelper

  setup do
    sign_in_as users(:one)
    @agent = create_agent(acts_as: "release-bot")
    @subscription = subscription_of(@agent, "https://agent.example.com/hooks?key=a-secret", approved: false)
  end

  test "the page of the agent says who asked for what, and where it would go, without secrets" do
    2.times { receive n: it }
    get edit_destination_path(@agent)

    assert_select "#subscription_#{@subscription.id}" do
      assert_select "a.list-title", "github to Release bot"
      assert_select "code", "https://agent.example.com/hooks?key=••••••••"
      assert_select ".badge", "Waits for approval · 2 held"
      assert_select "p", "Release bot asked for these events. Nothing goes to it before you approve. 2 events wait for that."
      assert_select "button", "Approve and send 2"
      assert_select "button", "Refuse"
    end
    assert_no_match(/a-secret|whsec_/, response.body)

    get destinations_path
    assert_select ".badge", "1 subscription to approve"
  end

  test "each button says which URL it is for, since an agent can have several for one source" do
    other = subscription_of(@agent, "https://agent.example.com/other", approved: false)
    get edit_destination_path(@agent)

    [ @subscription, other ].each do |subscription|
      assert_select "#subscription_#{subscription.id}" do
        address = css_select("#subscription_#{subscription.id} code").first
        assert_equal subscription.address, address.text
        assert_select "button[aria-describedby=#{address["id"]}]", 3
        assert_select "dialog p", /Nothing more goes to #{Regexp.escape(subscription.address)} from this source/
      end
    end
  end

  test "a person approves one, and the page says what goes out and who it was" do
    2.times { receive n: it }
    post subscription_approval_path(@subscription)

    assert_redirected_to edit_destination_path(@agent)
    follow_redirect!
    assert_select ".alert", /Approved github to Release bot. 2 events go out now, oldest first./
    assert_select "p", "Approved by one@example.com less than a minute ago."
    assert_equal users(:one), @subscription.reload.decided_by
    assert @subscription.approved?

    post subscription_approval_path(@subscription)
    assert_equal "This subscription does not wait for an approval any more.", flash[:alert]
  end

  test "a person refuses one, and it leaves the connections" do
    get connections_path
    assert_select "a.list-title", "github to Release bot"

    post subscription_refusal_path(@subscription)
    assert_redirected_to edit_destination_path(@agent)
    follow_redirect!
    assert_select ".badge", "Refused"
    assert_select "#subscription_#{@subscription.id} p", /Refused by one@example.com/
    assert_select "#subscription_#{@subscription.id} button", text: /Approve/, count: 0

    get connections_path
    assert_select "a.list-title", text: "github to Release bot", count: 0

    post subscription_approval_path(@subscription)
    assert @subscription.reload.refused?, "only the agent can ask again, once this one is deleted"
  end

  test "deleting one leads back to the agent" do
    delete connection_path(@subscription.connection)

    assert_redirected_to edit_destination_path(@agent)
    assert_equal 0, Subscription.count
  end

  test "a deleted agent leaves nothing behind, and its token opens nothing" do
    @subscription.approve(users(:one))
    @subscription.update_columns(health: "down", failing_since: Time.current, next_turn_at: 5.minutes.from_now)
    2.times { receive n: it }

    assert_difference -> { [ Connection.count, Subscription.count, Delivery.count ].sum }, -4 do
      delete destination_path(@agent)
    end
    assert_response :see_other
    assert_nothing_raised { perform_enqueued_jobs }

    mcp "events/list"
    assert_response :unauthorized
  end

  test "the page says which subscription is down, and the other ones go on" do
    other = subscription_of(@agent, "https://agent.example.com/other", source: sources(:shop))
    other.update_columns(health: "down", failing_since: Time.current, last_answer: "500 Internal Server Error")
    @subscription.approve(users(:one))
    get edit_destination_path(@agent)

    assert_select "#subscription_#{other.id} .badge", "Retrying"
    assert_select "#subscription_#{other.id} p", /Last answer 500 Internal Server Error/
    assert_select "#subscription_#{@subscription.id} .badge", "Approved"
  end

  test "the most events an hour is one of a few numbers" do
    patch subscription_path(@subscription), params: { subscription: { per_hour: 10 } }
    assert_redirected_to edit_destination_path(@agent)
    assert_equal [ 10, "Release bot takes 10 events an hour from github now." ], [ @subscription.reload.per_hour, flash[:notice] ]

    patch subscription_path(@subscription), params: { subscription: { per_hour: 7, secret: OTHER_SECRET, decision: "approved" } }
    assert_equal [ 10, SECRET, "waiting" ], @subscription.reload.values_at(:per_hour, :secret, :decision)
    assert_predicate flash[:alert], :present?
  end

  test "the page says what postie knows about who acted" do
    {
      [ "github", "release-bot" ] => "An event that GitHub says release-bot caused never goes back to the agent.",
      [ "github", "" ] => "GitHub says who acted. Fill in what the agent acts as, above, and an event that it caused never goes back to it.",
      [ "stripe", "release-bot" ] => "postie cannot tell which events the agent caused itself, because Stripe does not say who acted.",
      [ "generic", "release-bot" ] => "postie cannot tell which events the agent caused itself, because the sender does not say who acted.",
      [ nil, "release-bot" ] => "postie cannot tell which events the agent caused itself, because the sender does not say who acted."
    }.each do |(kind, acts_as), words|
      sources(:github).update_columns(kind:)
      @agent.update!(acts_as:)
      get edit_destination_path(@agent)

      assert_select "#subscription_#{@subscription.id} p", words
    end
  end

  test "nobody does any of this without a sign-in" do
    sign_out

    post subscription_approval_path(@subscription)
    assert_redirected_to new_session_path
    post subscription_refusal_path(@subscription)
    patch subscription_path(@subscription), params: { subscription: { per_hour: 600 } }
    patch destination_access_token_path(@agent)

    assert_equal [ "waiting", 60 ], @subscription.reload.values_at(:decision, :per_hour)
    assert_equal @agent, Destination::Agent.signed_in_with(@agent.new_access_token)
  end
end
