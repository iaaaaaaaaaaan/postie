require "test_helper"
require "test_helpers/press_test_helper"
require "test_helpers/slack_test_helper"

class AlertChannelsControllerTest < ActionDispatch::IntegrationTest
  include PressTestHelper, SlackTestHelper

  setup do
    sign_in_as users(:one)
    users(:one).update!(full_name: "Dana Cole")
    @answer = [ 200, {}, [ "ok" ] ]
    @slack = start_slack { @answer }
    @ops = Destination::Slack.create!(name: "#ops", webhook_url: "#{@slack.url}/ops")
    Destination::Http.create!(name: "bookkeeping", url: "https://api.example.com/hooks")
  end

  test "alerts go to the admins by mail until somebody chooses a channel, and then to that" do
    get destinations_path
    once = "When messages stop arriving, postie says so once, and once more when they arrive again."
    assert_equal [ "Alerts go to Dana Cole by mail", nil, once ], alerts
    assert_equal [ "#ops", "deploys", "Dana Cole, by mail (chosen)" ], choices("Change")

    press "#ops"
    assert_equal 1, @slack.messages.size
    follow_redirect!
    assert_select "[id=flash-notice]", /postie sent a first message to #ops\./
    assert_equal [ "Alerts go to #ops", nil, "#{once} If it cannot reach #ops, it mails Dana Cole." ], alerts
    assert_equal [ "#ops (chosen)", "deploys", "Dana Cole, by mail" ], choices("Change")

    press "Dana Cole, by mail"
    follow_redirect!
    assert_equal "Alerts go to Dana Cole by mail", alerts.first
  end

  test "a channel that does not take its first message is not chosen, and the page says why" do
    @answer = [ 403, {}, [ "action_prohibited" ] ]
    get destinations_path
    press "#ops"
    follow_redirect!

    assert_select "[id=flash-alert]", /#ops did not take a first message, so nothing changed\. Slack answered 403/
    assert_equal "Alerts go to Dana Cole by mail", alerts.first
  end

  test "a channel that does not answer in time is not chosen, and one that somebody deletes gets nothing" do
    slow = start_slack { sleep 2; @answer }
    @ops.update!(webhook_url: "#{slow.url}/ops")
    stub_const(TestDelivery, :TIME_LIMIT, 0.5) { patch alert_channel_path(destination_id: @ops) }
    assert_match(/so nothing changed\. Slack did not answer in time\./, flash[:alert])

    destinations(:deploys).tap { |deploys| deploys.update!(webhook_url: "#{@slack.url}/deploys") }.delete_later
    patch alert_channel_path(destination_id: destinations(:deploys))
    assert_empty @slack.messages
  end

  test "without a mail server, the page says that nobody hears of a failure, and whom the channel cannot replace" do
    without_mail do
      get destinations_path
      silence = "When messages stop arriving, nobody hears of it."
      assert_equal [ "Alerts go to nobody", "No mail server", "#{silence} Choose a channel." ], alerts
      assert_equal [ "#ops", "deploys" ], choices("Choose a channel")

      press "#ops"
      follow_redirect!
      assert_equal "Alerts go to #ops", alerts.first
      assert_match(/ If it cannot reach #ops, nobody hears of it, because it cannot send mail\.\z/, alerts.last)

      Destination::Slack.destroy_all
      get destinations_path
      assert_equal "#{silence} Add a channel of Slack or Discord.", alerts.last
      assert_select "#alerts summary", 0
    end
  end

  test "whoever deletes the channel reads first where the alerts go then" do
    projects(:main).update!(alert_destination: @ops)
    get edit_destination_path(@ops)
    assert_select "dialog p", "Alerts go there now. After this they go to Dana Cole by mail."
    without_mail { get edit_destination_path(@ops) }
    assert_select "dialog p", "Alerts go there now. After this they go to nobody."

    get edit_destination_path(destinations(:deploys))
    assert_select "dialog p", { text: /Alerts/, count: 0 }
  end

  test "anybody in the project chooses, and the change log says who did, and what it was before" do
    sign_in_as users(:two)
    patch alert_channel_path(destination_id: @ops)
    get changes_path
    assert_select "main", /two@example\.com changed the alerts of Main.*mail\s*#ops/m
    assert_select "main a", text: "Main", count: 0

    sign_in_as users(:one)
    get changes_path
    assert_select "main a[href=?]", edit_project_path(projects(:main)), "Main"
  end

  test "an endpoint cannot be chosen, since a program reads what goes there" do
    patch alert_channel_path(destination_id: Destination::Http.create!(name: "billing", url: "#{@slack.url}/billing"))

    assert_nil projects(:main).reload.alert_channel
    assert_empty @slack.messages
  end

  private
    # What stands under the list: the title, a state, and the sentences.
    def alerts
      row = css_select("#alerts").sole
      [ row.at_css(".list-title").text, row.at_css(".badge")&.text, row.at_css(".note").text ]
    end

    def choices(button)
      assert_select "#alerts summary", button
      css_select("#alerts .menu-item").map do |item|
        chosen = " (chosen)" if item.at_css("svg[aria-label=chosen]")
        "#{item.text.squish}#{chosen}"
      end
    end
end
