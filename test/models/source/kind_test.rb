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
    "stripe" => [
      [ "invoice.paid", {}, { object: "event", type: "invoice.paid" } ],
      [ "v1.billing.meter.error_report_triggered", {}, { object: "v2.core.event", type: "v1.billing.meter.error_report_triggered" } ],
      [ nil, {}, { object: "event" } ]
    ],
    "shopify" => [
      [ "orders/create · #1003", { "x-shopify-topic" => "orders/create" }, { name: "#1003" } ],
      [ "app/uninstalled", { "x-shopify-topic" => "app/uninstalled" }, {} ]
    ],
    "trello" => [
      [ "createCard · Rotate the keys", {}, { model: {}, action: { type: "createCard", data: { card: { name: "Rotate the keys" } } } } ],
      [ "updateBoard", {}, { model: {}, action: { type: "updateBoard", data: [] } } ]
    ],
    "dropbox" => [
      [ "files changed for 1 account", {}, { list_folder: { accounts: [ "dbid:a" ] } } ],
      [ "files changed for 2 accounts", {}, { list_folder: { accounts: [ "dbid:a", "dbid:b" ] } } ]
    ],
    "meta" => [
      [ "page · feed", {}, { object: "page", entry: [ { changes: [ { field: "feed" } ] } ] } ],
      [ "instagram", {}, { object: "instagram", entry: [ { messaging: [] } ] } ],
      [ "page", {}, { object: "page", entry: [] } ]
    ],
    "asana" => [ [ "task · changed", {}, { events: [ { action: "changed", resource: { resource_type: "task" } } ] } ] ],
    "sns" => [
      [ "Deploy finished", { "x-amz-sns-message-type" => "Notification" }, { Type: "Notification", Subject: "Deploy finished" } ],
      [ "Notification", { "x-amz-sns-message-type" => "Notification" }, [ "a raw message" ] ]
    ],
    "twilio" => [
      [ "SMS from +14155550100", {}, { AccountSid: "AC1", MessageSid: "SM1", From: "+14155550100" } ],
      [ "SMS from +14155550199 · delivered", {}, { AccountSid: "AC1", MessageSid: "SM1", From: "+14155550199", MessageStatus: "delivered" } ],
      [ "Call from +14155550100", {}, { AccountSid: "AC1", CallSid: "CA1", From: "+14155550100" } ]
    ],
    "uptime" => [ [ "api · down", {}, { monitor: "api", status: "down" } ] ],
    "generic" => [ [ nil, {}, { monitor: "api", status: "slow" } ], [ nil, {}, { object: "charge" } ], [ nil, {}, "event" ], [ nil, {}, nil ], [ nil, {}, { events: [], action: { type: 1 }, list_folder: [], entry: 1, AccountSid: "AC1" } ] ]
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

  test "a name is one line that the database can keep" do
    webhook = Webhook.new(headers: {}, body: { object: "event", type: "a\0\n  #{"b" * 300}", id: "evt_\0 1" }.to_json)
    kind = Source::Kind.find("stripe")

    assert_equal "a #{"b" * 250}...", kind.event_name(webhook)
    assert_equal "evt_ 1", kind.sender_id(webhook)
  end

  test "the id of the sender" do
    {
      "github" => [ { "x-github-delivery" => "72d3162e" }, {} ],
      "stripe" => [ {}, { id: "72d3162e" } ],
      "shopify" => [ { "x-shopify-webhook-id" => "72d3162e", "x-shopify-event-id" => "another" }, {} ],
      "trello" => [ {}, { action: { id: "72d3162e" } } ],
      "sns" => [ { "x-amz-sns-message-id" => "72d3162e" }, {} ],
      "twilio" => [ {}, { MessageSid: "72d3162e" } ]
    }.each do |key, (headers, payload)|
      assert_equal "72d3162e", Source::Kind.find(key).sender_id(Webhook.new(headers:, body: payload.to_json)), key
    end
    assert_equal "72d3162e delivered", Source::Kind.find("twilio").sender_id(Webhook.new(body: { MessageSid: "72d3162e", MessageStatus: "delivered" }.to_json))
    assert_nil Source::Kind.find("twilio").sender_id(Webhook.new(body: { MessageStatus: "delivered" }.to_json))
    assert_nil Source::Kind.find("stripe").sender_id(Webhook.new(body: '{"id":1}'))
    assert_nil Source::Kind::GENERIC.sender_id(Webhook.new(body: '{"id":"1"}'))
  end

  test "the editor of a connection knows the same kinds, and names events the same" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)

    assert_equal [ *Source::Kind::ALL, Source::Kind::WATCHED, Source::Kind::MAIL ].map(&:key).sort, JSON.parse(vm.eval_code("JSON.stringify(Object.keys(PostieEdges.sources))")).sort
    webhooks = Source::Kind::ALL.map { |kind| webhook_of(kind.sample) } + NAMES.values.flatten(1).map { |_, headers, payload| Webhook.new(headers:, body: payload.to_json) }
    webhooks.each do |webhook|
      kind = Source::Kind.of(webhook)
      input = { headers: webhook.headers, body: webhook.reading.payload }.to_json
      name = vm.eval_code("JSON.stringify(PostieEdges.sources.#{kind.key} === PostieEdges.sourceOf(#{input}) && PostieEdges.sourceOf(#{input}).describe(#{input}))")

      assert_equal kind.event_name(webhook).to_json, name, input
    end
  end

  test "the first message of a new connection says something about the sample of each kind" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)

    Source::Kind::ALL.each do |kind|
      webhook = webhook_of(kind.sample)
      event = Event.new(id: 1, source: sources(:github), created_at: Time.current, headers: webhook.headers, body: webhook.reading.body)
      input = event.envelope.to_json
      flow = JSON.parse(vm.eval_code("JSON.stringify(PostieEdges.starter('slack', PostieEdges.sourceOf(#{input})))"))

      Transform.run(flow, event.envelope, "slack") => Transform::Sent(payload:)
      assert_no_match(/undefined|null|\[object|: \z|\A:/, payload["text"], kind.key)
    end
  end

  test "the editor of a connection names a mail the same, and its first message has the subject, the sender and the text" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)
    source = Source.create!(name: "Device alerts", kind: "mail")
    events = [ source.receive_sample(Source::Kind::MAIL), *[ "Subject: Disk full", "From: Ada <ada@example.com>", "Cc: b@example.com" ].flat_map { InboundMail.receive("To: #{source.mail_address}\r\n#{it}\r\n\r\nText") } ]

    events.each do |event|
      input = event.envelope.to_json
      assert_equal [ event.name, "Mail" ], JSON.parse(vm.eval_code("((source, input) => JSON.stringify([ source.describe(input), source.title ]))(PostieEdges.sourceOf(#{input}), #{input})"))
    end

    flow = JSON.parse(vm.eval_code("JSON.stringify(PostieEdges.starter('slack', PostieEdges.sourceOf(#{events.first.envelope.to_json})))"))
    texts = events.map { |event| Transform.run(flow, event.envelope, "slack").payload["text"] }
    assert_match(/\ANon-compliance: iPad-\d+ · from alerts@mdm.example.com\niPad-\d+ is out of compliance: no passcode is set\.\nPolicy: Staff devices\z/, texts.first)
    assert_equal [ "Disk full · from \nText", "No subject · from ada@example.com\nText", "No subject · from \nText" ], texts.drop(1)
  end

  test "the editor of a connection names an item of a watched URL the same, and its first message has the title and the link" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)
    item = Watch::Item.new("7", { id: "7", title: "Version 2", link: "https://example.com/v2" }.to_json)
    source = Watch.for_new_source(name: "Releases", url: "https://example.com/feed").tap(&:save!).source
    event = source.add(item)
    input = event.envelope.to_json

    assert_equal [ event.name, "Watched URL" ], JSON.parse(vm.eval_code("((source, input) => JSON.stringify([ source.describe(input), source.title ]))(PostieEdges.sourceOf(#{input}), #{input})"))
    flow = JSON.parse(vm.eval_code("JSON.stringify(PostieEdges.starter('slack', PostieEdges.sourceOf(#{input})))"))
    Transform.run(flow, event.envelope, "slack") => Transform::Sent(payload:)
    assert_equal "Version 2 https://example.com/v2", payload["text"]
  end

  private
    def webhook_of(sample)
      Webhook.new(headers: sample.headers, body: sample.body)
    end
end
