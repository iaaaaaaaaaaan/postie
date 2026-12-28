require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class LostField::AlertsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, ActionMailer::TestCase::ClearTestDeliveries
  include DeliveryTestHelper, EndpointTestHelper, QueueTestHelper

  AMOUNT = "body.amount"

  setup do
    travel_to Time.utc(2026, 12, 19, 13, 5)
    @connection = connect(sources(:github), "#billing")
    @connection.update!(transform: sending({ path: AMOUNT }, { path: "body.currency" }))
  end

  test "the admins hear once that a field went missing, and once that it is back" do
    receive 30, had: true
    first = receive(3, had: false).first
    run_due_jobs
    assert_equal [ "A field is missing from the events of github" ], subjects
    assert_equal "Since December 19, 2026 13:05 UTC, invoice.paid events have come without amount. " \
      "Messages to #billing go out without it.", lines_of_last_mail.first
    page = "http://example.com/projects/#{projects(:main).id}/connections/#{@connection.id}/edit"
    assert_equal "Open the message: #{page}?event_id=#{Event.maximum(:id)}", lines_of_last_mail.second
    assert_operator first.created_at, :<, 1.second.ago
    assert_equal [ "amount" ], last_mail_as_html.css("code").map(&:text)

    receive 3, had: false
    AlertJob.perform_now
    assert_equal 1, subjects.size

    receive 1, had: true
    run_due_jobs
    assert_equal "github sends the field again", subjects.last
    assert_equal "invoice.paid events have amount again.", lines_of_last_mail.first
    assert_equal 2, subjects.size
  end

  test "a chat gets the time in the zone of its reader, and the name of the field as code" do
    slack = start_endpoint
    ops = Destination::Slack.create!(name: "#ops", webhook_url: "#{slack.url}/ops")
    projects(:main).update!(alert_destination: ops)
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ], since: Time.current)
    run_due_jobs

    text = JSON.parse(slack.requests.pop(true).body).fetch("text")
    at = "<!date^#{Time.current.to_i}^{date_short_pretty} at {time}|2026-12-19 13:05 UTC>"
    assert_equal "Since #{at}, invoice.paid events have come without `amount`.", text.lines.second.strip
  end

  test "fields that went missing together are one alert, and it says what becomes of the messages" do
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ])
    lose(@connection, "body.currency", topics: [ "invoice.paid" ])
    event = receive_event(sources(:github), { @connection => :skipped }, topic: "invoice.paid")
    event.deliveries.sole.update_columns(fields_found: { AMOUNT => false, "body.currency" => false })
    run_due_jobs

    assert_equal [ "2 fields are missing from the events of github" ], subjects
    assert_operator lines_of_last_mail.first, :end_with?,
      " without amount and currency. Nothing goes to #billing for these events."
  end

  test "whoever still looks for a field hears that postie no longer expects it, by the names from before" do
    ends = {
      "a save without it" => -> {
        @connection.update!(transform: sending("Hello"), destination: connect(sources(:shop), "#sales").destination)
      },
      "another source" => -> { @connection.update!(source: sources(:shop)) },
      "a press on Got it" => -> { LostField.close LostField.all },
      "a deletion" => -> {
        @connection.delete_later
        travel Deletable::TIME_TO_TAKE_BACK + 1.second
        Deletable.finish_deletions
      }
    }
    ends.each do |what, finish|
      LostField.delete_all
      lose(@connection, AMOUNT, topics: [ "invoice.paid" ])
      run_due_jobs
      ActionMailer::Base.deliveries.clear
      connection, source = @connection.name, @connection.source.name

      finish.call
      run_due_jobs
      assert_equal 1, subjects.size, what
      assert_equal "Nothing is left to do for #{connection}", subjects.sole, what
      assert_equal "postie no longer expects amount in invoice.paid events of #{source}.", lines_of_last_mail.first
    end
  end

  test "a deletion ends no field of another connection" do
    other = connect(sources(:github), "#ops")
    [ @connection, other ].each { |connection| lose(connection, AMOUNT, topics: [ "invoice.paid" ]) }
    @connection.delete_later
    travel Deletable::TIME_TO_TAKE_BACK + 1.second
    Deletable.finish_deletions

    assert_equal [ other ], LostField.all.map(&:connection)
  end

  test "a fault of postie at the fields of one connection keeps no other news" do
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ])
    receive_event(sources(:github), { connect(sources(:github), "#ops") => :failed })
    without_words { AlertJob.perform_now }
    assert_equal [ "#ops does not take what postie sends" ], subjects

    AlertJob.perform_now
    assert_equal "A field is missing from the events of github", subjects.last
  end

  test "a field that people heard of stays until the alert that it is over is written" do
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ])
    AlertJob.perform_now
    without_words { assert_raises(RuntimeError) { LostField.finish LostField.all } }

    assert_equal [ AMOUNT ], LostField.pluck(:path)
  end

  test "a field that somebody closed before anybody heard of it is no news" do
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ], since: 1.hour.ago)
    LostField.close LostField.all
    run_due_jobs

    assert_empty subjects
  end

  test "a field that somebody closed is no news when it comes back" do
    lose(@connection, AMOUNT, topics: [ "invoice.paid" ], since: 1.hour.ago)
    run_due_jobs
    LostField.close LostField.all
    run_due_jobs
    assert_equal "Nothing is left to do for github to #billing", subjects.last

    receive 1, had: true
    run_due_jobs
    assert_empty LostField.all
    assert_equal 2, subjects.size
  end

  test "nobody hears of a field at a connection that somebody deletes, and later of one that nobody could hear of" do
    without_mail do
      lose(@connection, AMOUNT, topics: [ "invoice.paid" ])
      run_due_jobs
    end
    @connection.delete_later
    AlertJob.perform_now
    assert_empty subjects

    @connection.last_change.undo
    AlertJob.perform_now
    assert_equal 1, subjects.size
  end

  private
    # As when postie stops before it wrote the alert.
    def without_words
      LostField::News.define_singleton_method(:new) { |_| raise "a fault" }
      yield
    ensure
      LostField::News.singleton_class.remove_method :new
    end

    # Events as their deliveries leave them, a second apart.
    def receive(count, had:)
      Array.new(count) do
        travel 1.second
        event = receive_event(sources(:github), { @connection => :queued }, topic: "invoice.paid")
        event.deliveries.sole.update!(status: :delivered, fields_found: { AMOUNT => had })
        event
      end
    end

    def subjects
      ActionMailer::Base.deliveries.map(&:subject)
    end

    def lines_of_last_mail
      ActionMailer::Base.deliveries.last.text_part.decoded.gsub("\r\n", "\n").split("\n\n").map(&:strip)
    end

    def last_mail_as_html
      Nokogiri::HTML(ActionMailer::Base.deliveries.last.html_part.decoded)
    end
end
