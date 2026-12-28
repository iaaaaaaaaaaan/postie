require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"
require "test_helpers/slack_test_helper"

class Project::AlertsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, ActionMailer::TestCase::ClearTestDeliveries
  include EndpointTestHelper, QueueTestHelper, SlackTestHelper

  setup do
    freeze_time
    @project = projects(:main)
    @answer = [ 200, {}, [ "ok" ] ]
    @slack = start_slack { @answer }
    @ops = Destination::Slack.create!(name: "#ops", webhook_url: "#{@slack.url}/ops")
    @url = Rails.application.routes.url_helpers.destinations_url(@project, anchor: "alerts")
  end

  test "a channel that somebody chooses gets a first message, and from then on the alerts, without a mail" do
    assert_nil @project.send_alerts_to(@ops)
    assert_equal [ <<~TEXT.chomp ], texts_sent_to(@slack)
      ✅ *postie sends its alerts here*
      When messages stop arriving, it says so once, and once more when they arrive again.
    TEXT

    fail_at_billing
    cause = Cause.sole.id
    wire = Rails.application.routes.url_helpers.wire_url(@project, cause_id: cause, anchor: "cause_#{cause}")
    assert_equal [ <<~TEXT.chomp ], texts_sent_to(@slack)
      ⚠️ *billing does not take what postie sends*
      Nothing is at this URL. The route moved or is gone.
      postie keeps what fails for 30 days. After the repair, send it again with one press.
      <#{wire}|Repair it in postie>
    TEXT
    assert_empty mails
    assert_empty Alert.all
  end

  test "Discord gets the same in its own markup" do
    discord = start_endpoint { [ 200, {}, [ "{}" ] ] }
    channel = Destination::Discord.create!(name: "#ops", webhook_url: "#{discord.url}/api/webhooks/1/a")
    names = { title: "*@everyone*", sentences: [ "*One*" ] }
    Alert.new(destination: channel, **names, link_text: "See it", url: @url).send_to_channel

    message = JSON.parse(discord.requests.pop(true).body)
    assert_equal "⚠️ **\\*\\@everyone\\***\n\\*One\\*\n[See it](<#{@url}>)", message["content"]
    assert_equal({ "parse" => [] }, message["allowed_mentions"])
  end

  test "a name that would call everybody in Slack is only text in an alert" do
    Alert.new(destination: @ops, title: "<!channel>", sentences: []).send_to_channel

    assert_equal [ "⚠️ *&lt;!channel&gt;*" ], texts_sent_to(@slack)
  end

  test "a channel that does not take the first message is not chosen, and postie says why" do
    @answer = [ 404, {}, [ "no_service" ] ]

    assert_match(/\ASlack answered 404 Not Found\. Nothing is at this URL\./, @project.send_alerts_to(@ops))
    assert_nil @project.reload.alert_channel
    assert_empty Alert.all
  end

  test "what nobody could hear of goes to the channel once there is one" do
    without_mail { fail_at_billing }
    assert_empty Alert.all

    @project.send_alerts_to(@ops)
    run_due_jobs
    assert_equal 2, @slack.messages.size
  end

  test "the admins get by mail what the channel does not take, once, and it is no failure of its own" do
    @project.update!(alert_destination: @ops)
    @answer = [ 404, {}, [ "no_service" ] ]
    fail_at_billing
    run_jobs_for 1.hour

    assert_equal [ "billing does not take what postie sends" ], mails.map(&:subject)
    footer = "This came by mail because postie could not reach #ops. Choose where alerts go: #{@url}"
    assert_equal footer, mails.sole.text_part.decoded.strip.lines.last
    assert_equal 1, @slack.messages.size
    assert_equal [ "billing" ], Cause.all.map { |cause| cause.place.name }
    assert_equal [ "up", 0 ], @ops.reload.values_at(:health, :failures)
  end

  test "the admins get by mail what postie cannot make a message of, as when the server is too busy" do
    @project.update!(alert_destination: @ops)
    @project.alert(about: "a cause", title: "It fails", sentences: [])
    no_result = "#{Transform::SOURCE};\nfunction postieRun() { return \"\" }"
    stub_const(Transform, :SOURCE, no_result) { run_due_jobs }

    assert_equal [ "It fails" ], mails.map(&:subject)
    assert_empty @slack.messages
  end

  test "what a channel that is down does not take within a minute goes by mail, without a try there" do
    @project.update!(alert_destination: @ops)
    @ops.update_columns(health: "down", failing_since: 1.hour.ago, next_turn_at: Time.current)
    fail_at_billing
    DeliveryJob.perform_now(@ops.id)
    travel 59.seconds
    AlertJob.perform_now
    assert_empty mails

    travel 1.second
    AlertJob.perform_now
    assert_equal 1, mails.size
    assert_empty @slack.messages
  end

  test "an alert that is on its way to the channel does not go by mail too" do
    @ops.alerts.create!(about: "a cause", title: "It fails", sentences: []).claim
    travel 2.minutes
    AlertJob.perform_now

    assert_empty mails
  end

  test "an alert goes before the messages of its channel, and leaves them their places" do
    discord = start_endpoint { [ 200, {}, [ "{}" ] ] }
    channel = Destination::Discord.create!(name: "#ops", webhook_url: "#{discord.url}/api/webhooks/1/a")
    Connection.create!(source: sources(:github), destination: channel, transform: sending("Hello"))
    3.times { sources(:github).events.create!(body: "{}", headers: {}) }
    2.times { |n| channel.alerts.create!(about: "cause #{n}", title: "Alert #{n}", sentences: []) }

    turns = Array.new(4) { channel.send(:start_turn) }
    assert_equal [ [ "Alert 0" ], Delivery.order(:id).first(2), nil ],
      [ turns.first(1).map(&:title), turns[1, 2], turns.last ], "the second alert waits for the first"
  end

  test "alerts go by mail from the moment that somebody deletes the channel, and to the channel after an undo" do
    @project.update!(alert_destination: @ops)
    @ops.delete_later
    fail_at_billing
    assert_equal 1, mails.size

    assert @ops.last_change.undo
    assert_equal @ops, @project.reload.alert_channel
  end

  test "an alert that waits for a channel goes by mail when the channel is deleted for good" do
    @project.update!(alert_destination: @ops)
    @project.alert(about: "a cause", title: "It fails", sentences: [])
    @ops.destroy!
    run_due_jobs

    assert_equal [ "It fails" ], mails.map(&:subject)
    assert_nil @project.reload.alert_destination_id
  end

  test "alerts never go to a destination of another project" do
    project = Project.create!(name: "Other")
    other = Destination::Slack.create!(project:, name: "#ops", webhook_url: @ops.webhook_url)

    assert_raises(ActiveRecord::RecordInvalid) { @project.update!(alert_destination: other) }
  end

  test "the change log says who changed where alerts go, by the names of then" do
    @project.update!(alert_destination: @ops)
    @project.update!(alert_destination: nil)

    assert_equal [ [ "postie changed the alerts of Main", [ "mail", "#ops" ] ],
      [ "postie changed the alerts of Main", [ "#ops", "mail" ] ] ],
      Change.last(2).map { |change| [ change.sentence, change.details.dig("names", "alert_destination_id") ] }
  end

  private
    def fail_at_billing
      endpoint = start_endpoint { [ 404, {}, [] ] }
      destination = Destination::Http.create!(name: "billing", url: endpoint.url)
      Connection.create!(source: sources(:github), destination:, transform: Transform.starter("http"))
      sources(:github).events.create!(body: "{}", headers: {})
      run_due_jobs
    end

    def mails
      ActionMailer::Base.deliveries
    end
end
