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

  {
    "nothing" => "",
    "text" => "hello",
    "a form" => "payload=%7B%7D",
    "two values" => "{}{}",
    "a byte order mark" => "﻿{}",
    "invalid UTF-8" => "\"\xFF\"",
    "half of a surrogate pair" => '"\ud83d"',
    "too many levels" => "[" * 102 + "]" * 102
  }.each do |content, body|
    test "a body with #{content} is invalid" do
      event = sources(:github).events.new(headers: {}, body:)

      assert event.invalid?
      assert event.errors.include?(:body)
    end
  end

  test "the envelope holds the body, the headers in lower case, the event and the source" do
    event = sources(:github).events.create!(headers: { "Content-Type" => "application/json", "X-GitHub-Event" => "push" }, body: '{"ref":"refs/heads/main","n":1e400}', created_at: "2026-12-11 09:37:00.123456 UTC")

    assert_equal({
      body: { "ref" => "refs/heads/main", "n" => Float::INFINITY },
      headers: { "content-type" => "application/json", "x-github-event" => "push" },
      event: { id: event.id, url: "http://example.com/events/#{event.id}", received_at: "2026-12-11T09:37:00.123Z" },
      source: { name: "github" }
    }, event.envelope)
    assert_equal({ "ref" => "refs/heads/main", "n" => nil }, JSON.parse(event.envelope.to_json)["body"])
  end

  test "the envelope of a request that a person let in says when it first came" do
    event = sources(:github).events.create!(headers: {}, body: "{}", refused_at: "2026-12-11 09:37:00 UTC")

    assert_equal "2026-12-11T09:37:00.000Z", event.envelope.dig(:event, :received_at)
  end

  test "deleting a source deletes its events, and no others" do
    other_event = sources(:shop).events.create!(headers: {}, body: "{}")

    sources(:github).destroy!

    assert_equal [ other_event ], Event.all
  end
end
