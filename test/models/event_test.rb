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

  test "a body that is not JSON is refused" do
    assert_predicate sources(:github).events.new(headers: {}, body: "hello"), :invalid?
  end

  test "postie keeps an event for 90 days, sent or not, and all of its deliveries go with it" do
    Event.delete_all
    connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
    old, recent = [ 90.days + 1.minute, 90.days - 1.minute ].map do |age|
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

    assert_equal({
      body: { "ref" => "refs/heads/main", "n" => Float::INFINITY },
      headers: { "content-type" => "application/json", "x-github-event" => "push" },
      event: { id: event.id, url: "http://example.com/events/#{event.id}", received_at: "2026-12-11T09:37:00.123Z", kind: "push", what: "octocat pushed to main", link: "http://example.com/events/#{event.id}" },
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
end
