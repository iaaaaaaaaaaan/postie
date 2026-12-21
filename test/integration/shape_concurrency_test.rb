require "test_helper"
require "test_helpers/lock_test_helper"
require "test_helpers/sender_streams"
require "test_helpers/slack_test_helper"

class ShapeConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper, SenderStreams, SlackTestHelper

  self.use_transactional_tests = false

  setup do
    Event.delete_all
    @source = sources(:github)
    @slack = start_slack
    @connection = travel_to(1.week.ago) { connect(@source, "#{@slack.url}/services/deploys", transform: sending("By ", { path: "body.sender.login" })) }
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }
  end

  teardown { [ Attempt, Delivery, Event, Connection, Source ].each(&:delete_all) }

  test "a webhook, its delivery and a second judge do not wait for a judge at work" do
    while_judging do
      event = within_seconds { Source.find(@source.id).receive(Webhook.new(body: { sender: { login: "octocat" } }.to_json)) }
      within_seconds { DeliveryJob.perform_now(event.deliveries.sole.id) }
      within_seconds { LineJob.perform_now(@connection.destination_id) } # Slack takes one message at a time, in a line.
      within_seconds { Shape.judge }

      assert_equal [ "By octocat" ], texts_sent_to(@slack)
    end

    assert_equal 5, @connection.lost_fields.sole.event_ids.size
  end

  test "a person who saves a message does not wait until postie has looked at those of other connections" do
    travel_to(1.week.ago) { connect(@source, "#{@slack.url}/services/eng", transform: @connection.transform) }
    looks = 0

    # To offer a fix, postie reads the deliveries of each connection once.
    saving = ->(event) do
      next unless event.payload[:sql].include?('FROM "deliveries"') && (looks += 1) == 2

      within_seconds { Connection.find(@connection.id).update!(transform: sending("Hello")) }
    end
    ActiveSupport::Notifications.subscribed(saving, "sql.active_record") { Shape::Judge.new(@source).judge }

    assert_equal 2, looks
    assert_equal %w[ settled missed ], LostField.order(:connection_id).pluck(:standing)
  end

  test "a person who saves the message while postie judges it gets the new message judged" do
    save = nil

    while_judging do
      save = Thread.new { Connection.find(@connection.id).update!(transform: sending("Hello")) }
      wait_until_blocked 2
    end

    save.value
    assert_predicate @connection.lost_fields.sole, :settled?
  end

  test "a judge that finds a field missing from a message that a person just replaced looks at the new message" do
    judge = nil

    Connection.transaction do
      Connection.find(@connection.id).update!(transform: sending("Hello"))
      judge = Thread.new { Shape::Judge.new(Source.find(@source.id)).judge }
      wait_until_blocked 1
    end

    judge.value
    assert_predicate @connection.lost_fields.sole, :settled?
  end

  test "a judge finds nothing for a connection that a person just gave another source" do
    judge = nil

    Connection.transaction do
      Connection.find(@connection.id).update!(source: Source.create!(name: "billing"))
      judge = Thread.new { Shape::Judge.new(Source.find(@source.id)).judge }
      wait_until_blocked 1
    end

    judge.value
    assert_empty @connection.lost_fields
  end

  private
    # The table lock stops the judge where it holds the most locks, before it stores what it found.
    def while_judging
      judge = nil

      LostField.transaction do
        LostField.lease_connection.execute "LOCK TABLE lost_fields IN SHARE MODE"
        judge = Thread.new { Shape::Judge.new(Source.find(@source.id)).judge }
        wait_until_blocked 1
        yield
      end
    ensure
      judge&.value
    end

    def within_seconds(&block)
      thread = Thread.new(&block)

      assert thread.join(5), "it waits for the judge"
      thread.value
    end
end
