require "test_helper"

class EventTest < ActiveSupport::TestCase
  {
    "an object" => [ '{"a":[1,"é"]}', { "a" => [ 1, "é" ] } ],
    "a number" => [ "1", 1 ],
    "a string" => [ '"a"', "a" ],
    "null" => [ "null", nil ],
    "a key that repeats" => [ '{"a":1,"a":2}', { "a" => 2 } ],
    "an escaped null character" => [ '"\u0000"', "\0" ],
    "a number out of range" => [ "1e400", Float::INFINITY ]
  }.each do |content, (body, payload)|
    test "a body with #{content} is JSON" do
      event = sources(:github).events.create!(headers: {}, body:)

      assert_equal body, event.reload.body
      payload.nil? ? assert_nil(event.payload) : assert_equal(payload, event.payload)
    end
  end

  test "postie keeps an event for 30 days, sent or not, and all of its deliveries go with it" do
    Event.delete_all
    connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
    old, recent = [ 30.days + 1.minute, 30.days - 1.minute ].map do |age|
      travel_to(age.ago) do
        Array.new(3) { sources(:github).receive(Webhook.new(body: "{}")) }.each { it.deliveries.sole.attempts.create!(sent_at: Time.current, duration: 1, request_body: "{}") }
      end
    end
    connection.deliveries.where(event: [ old.second, recent.second ]).update_all(status: "delivered")
    connection.deliveries.where(event: [ old.second, recent.second ]).send_second_time(by: users(:one))
    connection.pause

    Event.expire

    assert_equal recent, Event.order(:id)
    assert_equal recent.map(&:id).values_at(0, 1, 2, 1), Delivery.order(:id).pluck(:event_id)
    assert_equal recent.map(&:id), Attempt.order(:id).map { it.delivery.event_id }
  end

  test "the envelope holds the body, the headers in lower case, the event and the source" do
    event = sources(:github).events.create!(headers: { "Content-Type" => "application/json", "X-GitHub-Event" => "push" }, body: '{"ref":"refs/heads/main","n":1e400}', topic: "push", what: "octocat pushed to main", created_at: "2026-12-11 09:37:00.123456 UTC")

    url = "http://example.com/projects/#{projects(:main).id}/events/#{event.id}"
    assert_equal({
      body: { "ref" => "refs/heads/main", "n" => Float::INFINITY },
      headers: { "content-type" => "application/json", "x-github-event" => "push" },
      event: {
        id: event.id,
        url:,
        received_at: "2026-12-11T09:37:00.123Z",
        kind: "push",
        what: "octocat pushed to main",
        link: url
      },
      source: { name: "github" }
    }, event.envelope)
    assert_equal({ "ref" => "refs/heads/main", "n" => nil }, JSON.parse(event.envelope.to_json)["body"])
  end

  test "the envelope as JSON is the same, without a parse of the body" do
    event = sources(:github).events.create!(headers: { "Accept" => "*/*" }, body: '{"n":1.0}')
    json = nil

    assert_equal 0, parses_of(event.body) { json = event.envelope_json }
    assert_equal event.envelope.to_json, json
  end

  test "the envelope opens the JSON that Amazon SNS sends as a text, and the event keeps it as it came" do
    message = '{"AlarmName":"checkout-5xx","Threshold":5.0,"Trigger":{"Dimensions":[{"name":"ApiName"}]}}'
    event = event_of_amazon_sns(message)

    opened = Event::Fields.new(event).envelope["body"]

    assert_equal JSON.parse(message), opened["Message"]
    assert_equal "Notification", opened["Type"]
    assert_includes event.envelope_json, message
    assert_equal opened, event.envelope[:body]
    assert_equal message, JSON.parse(event.reload.body)["Message"]
  end

  {
    "a text" => "Backup finished",
    "a text that starts like a list" => "[main] deployed",
    "a number" => "42",
    "a text in JSON" => '"Backup finished"',
    "JSON that ends too soon" => '{"AlarmName":',
    "JSON that is deeper than postie reads" => "#{"[" * 100}#{"]" * 100}"
  }.each do |name, message|
    test "the envelope leaves #{name} on Amazon SNS a text" do
      assert_equal message, JSON.parse(event_of_amazon_sns(message).envelope_json).dig("body", "Message")
    end
  end

  # An endless number has no JSON of its own, so whatever writes such a body anew fails.
  {
    "beside the message" => '{"Type":"Notification","Message":"{\\"AlarmName\\":\\"a\\"}","n":1e400} ',
    "in the message" => '{"Type":"Notification","Message":"{\\"AlarmName\\":\\"a\\",\\"n\\":1e400}"}',
    "in place of the message" => '{"Type":"Notification","Message":{"n":1e400}}',
    "in a list as the body" => "[1e400]"
  }.each do |place, body|
    test "a number that is too large #{place} on Amazon SNS stops neither a transform nor the wire" do
      event = sources(:shop).receive(Webhook.new(headers: { "x-amz-sns-message-type" => "Notification" }, body:))

      sent = Transform.run_event(Transform.starter("slack", "sns"), event, "slack")

      assert_instance_of Transform::Sent, sent
      assert_equal "Notification", Event.described.find(event.id).summary.title
      assert_equal body, event.reload.body
    end
  end

  test "the envelope opens what a person pasted at a source of Amazon SNS" do
    source = Source.create!(name: "Alarms", kind: "sns")

    event = source.paste({ Type: "Notification", Message: '{"AlarmName":"checkout-5xx"}' }.to_json, by: users(:one))

    assert_equal "checkout-5xx", event.envelope.dig(:body, "Message", "AlarmName")
  end

  test "the envelope calls an event that says nothing a new one, so that a message does too" do
    assert_equal "New event", sources(:github).events.create!(headers: {}, body: "{}").envelope.dig(:event, :what)
  end

  test "the envelope of a request that a person let in says when it first came" do
    event = sources(:github).events.create!(headers: {}, body: "{}", refused_at: "2026-12-11 09:37:00 UTC")

    assert_equal "2026-12-11T09:37:00.000Z", event.envelope.dig(:event, :received_at)
  end

  test "an event is a sample when postie made it" do
    source = sources(:github)

    assert_predicate source.receive(source.sample(source.sender)), :sample?
    assert_not_predicate source.receive(Webhook.new(headers: { "user-agent" => "GitHub-Hookshot/1" }, body: "{}")), :sample?
  end

  test "deleting a source deletes its events, and no others" do
    other_event = sources(:shop).events.create!(headers: {}, body: "{}")

    sources(:github).destroy!

    assert_equal [ other_event ], Event.all
  end

  private
    def event_of_amazon_sns(message)
      body = { Type: "Notification", TopicArn: "arn:aws:sns:us-west-2:123456789012:deploys", Message: message }.to_json

      sources(:shop).receive Webhook.new(headers: { "x-amz-sns-message-type" => "Notification" }, body:)
    end
end
