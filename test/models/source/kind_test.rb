require "test_helper"

class Source::KindTest < ActiveSupport::TestCase
  test "a webhook looks like the kind that sends it" do
    Source::Kind::ALL.each { |kind| assert_equal kind, Source::Kind.of(webhook_of(kind.sample)) }
  end

  NAMES = {
    "github" => [
      [ "push", { "x-github-event" => "push" }, {} ],
      [ "issues · opened", { "x-github-event" => "issues" }, { action: "opened" } ],
      [ "issues", { "x-github-event" => "issues" }, { action: 1 } ],
      [ "push", { "x-github-event" => "push" }, [ "action" ] ]
    ],
    "sns" => [
      [ "Deploy finished", { "x-amz-sns-message-type" => "Notification" }, { Type: "Notification", Subject: "Deploy finished" } ],
      [ "Notification", { "x-amz-sns-message-type" => "Notification" }, [ "a raw message" ] ]
    ],
    "generic" => [ [ nil, {}, { monitor: "api", status: "slow" } ], [ nil, {}, { object: "charge" } ], [ nil, {}, "event" ], [ nil, {}, nil ], [ nil, {}, { action: { type: 1 }, Subject: "Deploy finished" } ] ]
  }.freeze

  NAMES.each do |key, examples|
    test "the names of #{key} events" do
      examples.each do |name, headers, payload|
        webhook = Webhook.new(headers:, body: payload.to_json)
        kind = Source::Kind.of(webhook)

        assert_equal [ key, name ], [ kind.key, kind.event_name(webhook) ], payload
      end
    end
  end

  {
    "an alarm on SNS" => [ 'ALARM: "checkout-5xx" in US East: Threshold Crossed: 3 datapoints were greater than 5.', :sns, { Subject: 'ALARM: "checkout-5xx" in US East', Message: { AlarmName: "checkout-5xx", NewStateReason: "Threshold Crossed: 3 datapoints were greater than 5." }.to_json } ],
    "an alarm as SNS delivers it raw" => [ "checkout-5xx: Threshold Crossed.", :sns, { AlarmName: "checkout-5xx", NewStateReason: "Threshold Crossed." } ],
    "a text on SNS" => [ "Backup finished: 42 GB in 11 minutes", :sns, { Subject: "Backup finished", Message: "\n42 GB in 11 minutes\nNo errors." } ],
    "a text without a subject" => [ "Certificate ends in 14 days", :sns, { Message: "Certificate ends in 14 days" } ],
    "a text as SNS delivers it raw" => [ "Certificate ends in 14 days", :sns, "Certificate ends in 14 days\nRenew it." ],
    "a number on SNS" => [ "42", :sns, { Message: "42" } ],
    "an event of an app on SNS" => [ "order.paid: Order 1042", :sns, { Message: { type: "order.paid", data: { name: "Order 1042" } }.to_json } ],
    "JSON on SNS that says nothing" => [ "Amazon S3 Notification", :sns, { Subject: "Amazon S3 Notification", Message: { Records: [ {} ] }.to_json } ],
    "SNS that says nothing" => [ "Notification", :sns, { Message: { Records: [ {} ] }.to_json } ],
    "a message on SNS that is no text" => [ "Notification", :sns, { Message: { id: 1 } } ],
    "a text after 10,000 spaces" => [ nil, :sns, { Subject: "#{" " * 10_000}late" } ],
    "a null character on SNS" => [ "Backup finished", :sns, { Subject: "Backup finished", Message: "42\0 GB" } ],
    "a thin event" => [ "contact.created", nil, { type: "contact.created", timestamp: "2026-12-27T09:30:00Z", data: { id: "1f81eb52-5198-4599-803e-771906343485" } } ],
    "a full event" => [ "contact.created: Fern Studio", nil, { type: "contact.created", timestamp: "2026-12-27T09:30:00Z", data: { id: "1f81eb52-5198-4599-803e-771906343485", type: "contact", fullName: "Fern Studio", phoneNumber: "555-0100" } } ],
    "a full event with its data at the top" => [ "contact.created: Fern Studio", nil, { type: "contact.created", timestamp: "2026-12-27T09:30:00Z", fullName: "Fern Studio" } ],
    "an event with a name beside its data" => [ "contact.created: Fern Studio", nil, { type: "contact.created", timestamp: "2026-12-27T09:30:00Z", workspace_name: "acme", data: { fullName: "Fern Studio" } } ],
    "an event with a text beside its data" => [ "monitor.down: No answer for 5 minutes", nil, { type: "monitor.down", timestamp: "2026-12-27T09:30:00Z", message: "No answer for 5 minutes", data: { hostname: "web-3" } } ],
    "a secret in an event" => [ "password.reset", nil, { type: "password.reset", timestamp: "2026-12-27T09:30:00Z", data: { token: "k7mQ2vXp", email: "one@example.com" } } ],
    "a title" => [ "Disk almost full", nil, { host: "web-3", title: "Disk almost full\nSince 10:00", message: "93%" } ],
    "an event whose name is its type" => [ "user_create", nil, { event_name: "user_create", user_id: 7 } ],
    "an event with nothing in words" => [ "stock.low", nil, { title: "", message: { text: 1 }, name: nil, event: "stock.low", sku: "MUG-01" } ],
    "a body that follows no convention" => [ nil, nil, { token: "k7mQ2vXp", email: "one@example.com" } ],
    "a text" => [ "Disk almost full", nil, "Disk almost full\nSince 10:00" ],
    "a list" => [ nil, nil, [ { id: 1, ok: true } ] ],
    "more than a chat needs" => [ "#{"a" * 497}...", nil, { message: "a" * 20_000 } ]
  }.each do |name, (what, sender, payload)|
    test "#{name} says what happened, and links to its page in postie" do
      webhook = Webhook.new(headers: sender ? { "x-amz-sns-message-type" => "Notification" } : {}, body: payload.to_json)

      assert_equal({ what:, link: nil }, Source::Kind.of(webhook).tells(webhook))
    end
  end

  test "a name is one line that the database can keep" do
    webhook = Webhook.new(headers: { "x-amz-sns-message-id" => "72d3\0 1" }, body: { Subject: "a\0\n  #{"b" * 300}" }.to_json)
    kind = Source::Kind.find("sns")

    assert_equal "a #{"b" * 250}...", kind.event_name(webhook)
    assert_equal "72d3 1", kind.sender_id(webhook)
  end

  test "the id of the sender" do
    { "github" => "x-github-delivery", "sns" => "x-amz-sns-message-id" }.each do |key, header|
      assert_equal "72d3162e", Source::Kind.find(key).sender_id(Webhook.new(headers: { header => "72d3162e" }, body: "{}")), key
    end
    assert_nil Source::Kind::GENERIC.sender_id(Webhook.new(body: '{"id":"1"}'))
  end

  test "the editor of a connection knows the same kinds, and names events the same" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)

    assert_equal Source::Kind::ALL.map(&:key).sort, JSON.parse(vm.eval_code("JSON.stringify(Object.keys(PostieEdges.sources))")).sort
    webhooks = Source::Kind::ALL.map { |kind| webhook_of(kind.sample) } + NAMES.values.flatten(1).map { |_, headers, payload| Webhook.new(headers:, body: payload.to_json) }
    webhooks.each do |webhook|
      kind = Source::Kind.of(webhook)
      input = { headers: webhook.headers, body: webhook.reading.payload, event: { kind: kind.topic(webhook) } }.to_json
      name = vm.eval_code("JSON.stringify(PostieEdges.sources.#{kind.key} === PostieEdges.sourceOf(#{input}) && (PostieEdges.sourceOf(#{input}).describe?.(#{input}) || #{input}.event.kind))")

      assert_equal (kind.event_name(webhook) || kind.topic(webhook)).to_json, name, input
    end
  end

  test "the first message of a new connection says something about the sample of each kind" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)

    Source::Kind::ALL.each do |kind|
      webhook = webhook_of(kind.sample)
      event = Event.new(id: 1, source: sources(:github), created_at: Time.current, headers: webhook.headers, body: webhook.reading.body, topic: kind.topic(webhook), **kind.tells(webhook))
      input = event.envelope.to_json
      flow = JSON.parse(vm.eval_code("JSON.stringify(PostieEdges.starter('slack', PostieEdges.sourceOf(#{input})))"))

      Transform.run(flow, event.envelope, "slack") => Transform::Sent(payload:)
      assert_no_match(/undefined|null|\[object|: \z|\A:/, payload["text"], kind.key)
    end
  end

  private
    def webhook_of(sample)
      Webhook.new(headers: sample.headers, body: sample.body)
    end
end
