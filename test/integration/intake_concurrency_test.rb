require "test_helper"
require "test_helpers/lock_test_helper"

class IntakeConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    Event.delete_all
    @source = sources(:github)
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_wrong")
  end

  teardown { [ RefusedRequest, Event, Source ].each(&:delete_all) }

  test "two presses at the same moment let a request in once" do
    @source.receive(signed_webhook)
    @source.paste_signing_secret("whsec_right")
    presses = []

    RefusedRequest.transaction do
      RefusedRequest.lock.load
      presses = Array.new(2) { Thread.new { Source.find(@source.id).let_in_refused_requests } }
      wait_until_blocked presses.size
    end

    assert_equal [ 0, 1 ], presses.map(&:value).sort
    assert_equal 1, Event.count
    assert_empty RefusedRequest.all
  end

  test "a request that is refused while a person saves the right secret passes with it" do
    refusal = nil

    Source.transaction do
      stale = Source.find(@source.id)
      Source.find(@source.id).paste_signing_secret("whsec_right")
      refusal = Thread.new { stale.receive(signed_webhook) }
      wait_until_blocked 1
    end

    assert_equal 401, refusal.value.status
    assert @source.refused_requests.sole.passes
  end

  test "a webhook does not wait for a request that postie refuses at the same moment" do
    refusal = nil

    # The table lock stops the refusal while it holds the lock of the source.
    RefusedRequest.transaction do
      RefusedRequest.lease_connection.execute "LOCK TABLE refused_requests IN SHARE MODE"
      refusal = Thread.new { Source.find(@source.id).receive(Webhook.new(body: "hello")) }
      wait_until_blocked 1
      receipt = Thread.new { Source.find(@source.id).events.create!(headers: {}, body: "{}") }

      assert receipt.join(5), "the webhook waits"
    end

    assert_equal 400, refusal.value.status
  end

  test "requests that arrive at the same moment leave no more than the limit" do
    stub_const(RefusedRequest, :KEPT, 3) do
      Array.new(6) { Thread.new { Source.find(@source.id).receive(Webhook.new(body: "hello")) } }.each(&:value)
    end

    assert_equal 3, RefusedRequest.count
  end

  test "two first webhooks at the same moment settle on one kind" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    stale = Source.find(first.id)

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    stale.receive(Webhook.new(headers: { "x-shopify-topic" => "orders/create" }, body: "{}"))

    assert_equal [ "github", "GitHub" ], [ first.reload.kind, first.name ]
  end

  private
    def signed_webhook
      signature = Source::Kind.find("stripe").signature.write("{}", secret: "whsec_right")

      Webhook.new(headers: { "stripe-signature" => signature }, body: "{}")
    end
end
