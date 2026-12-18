require "test_helper"

class Source::KindTest < ActiveSupport::TestCase
  test "a webhook looks like the kind that sends it" do
    Source::Kind::ALL.each { |kind| assert_equal kind, Source::Kind.of(webhook_of(kind.sample)) }
  end

  {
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
    "uptime" => [ [ "api · down", {}, { monitor: "api", status: "down" } ] ],
    "generic" => [ [ nil, {}, { monitor: "api", status: "slow" } ], [ nil, {}, { object: "charge" } ], [ nil, {}, "event" ], [ nil, {}, nil ] ]
  }.each do |key, examples|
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
      "shopify" => [ { "x-shopify-webhook-id" => "72d3162e", "x-shopify-event-id" => "another" }, {} ]
    }.each do |key, (headers, payload)|
      assert_equal "72d3162e", Source::Kind.find(key).sender_id(Webhook.new(headers:, body: payload.to_json)), key
    end
    assert_nil Source::Kind.find("stripe").sender_id(Webhook.new(body: '{"id":1}'))
    assert_nil Source::Kind::GENERIC.sender_id(Webhook.new(body: '{"id":"1"}'))
  end

  test "the editor of a connection knows the same kinds, and names events the same" do
    vm = Quickjs::VM.new
    vm.eval_code(Transform::SOURCE)

    assert_equal Source::Kind::ALL.map(&:key), JSON.parse(vm.eval_code("JSON.stringify(Object.keys(PostieEdges.sources))"))
    Source::Kind::ALL.each do |kind|
      webhook = webhook_of(kind.sample)
      input = { headers: webhook.headers, body: webhook.reading.payload }.to_json
      name = vm.eval_code("JSON.stringify(PostieEdges.sources.#{kind.key} === PostieEdges.sourceOf(#{input}) && PostieEdges.sourceOf(#{input}).describe(#{input}))")

      assert_equal kind.event_name(webhook).to_json, name, kind.key
    end
  end

  private
    def webhook_of(sample)
      Webhook.new(headers: sample.headers, body: sample.payload.to_json)
    end
end
