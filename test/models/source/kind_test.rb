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

  private
    def webhook_of(sample)
      Webhook.new(headers: sample.headers, body: sample.body)
    end
end
