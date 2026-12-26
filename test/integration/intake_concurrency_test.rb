require "test_helper"
require "test_helpers/lock_test_helper"

class IntakeConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper

  self.use_transactional_tests = false

  setup do
    Event.delete_all
    @source = sources(:github)
    @source.update!(signature_check: "github")
    @source.paste_signing_secret("wrong")
  end

  teardown { [ RefusedRequest, Event, Destination, Source ].each(&:delete_all) }

  test "two presses at the same moment let a request in once" do
    @source.receive(signed_webhook)
    @source.paste_signing_secret("right")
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
      Source.find(@source.id).paste_signing_secret("right")
      refusal = Thread.new { stale.receive(signed_webhook) }
      wait_until_blocked 1
    end

    assert_equal 401, refusal.value.status
    assert @source.refused_requests.sole.passes
  end

  test "a person who picks another service while the first webhook comes in changes nothing" do
    waiting = Source.create!(name: "GitHub", kind: "github")
    change = nil

    Source.transaction do
      waiting.receive(waiting.sample(waiting.sender))
      change = Thread.new { Source.find(waiting.id).change_sender("sns") }
      wait_until_blocked 1
    end

    assert_not change.value
    assert_equal "github", waiting.reload.kind
  end

  test "a person who turns the check off while the first signed webhook comes in is right" do
    source = Source.create!(name: "GitHub", kind: "github")
    webhook = Source::GithubSignature.sign(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"), source.signing_secret)
    intake = nil

    Source.transaction do
      before = Source.find(source.id)
      source.update!(signature_check: "github")
      source.update!(signature_check: nil)
      intake = Thread.new { before.receive(webhook) }
      wait_until_blocked 1
    end

    assert_instance_of Event, intake.value
    assert_nil source.reload.signature_check
  end

  test "a person who changes the sender or the check while the first signed webhook comes in is right" do
    { change_setup: { kind: "sns" }, change_check: "" }.each do |change, to|
      source = Source.create!(name: change.to_s, kind: "github")
      webhook = Source::GithubSignature.sign(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"), source.signing_secret)
      stale, late = Source.find(source.id), nil

      Source.transaction do
        assert_equal "github", source.receive(webhook).signature_check
        late = Thread.new { stale.public_send(change, to) }
        wait_until_blocked 1
      end

      assert late.value
      assert_equal [ nil, nil ], source.reload.values_at(:signature_check, :signing_secret), change
    end
  end

  test "a webhook does not wait for a request that postie refuses at the same moment" do
    refusal = nil

    # The table lock stops the refusal while it holds the lock of the source.
    RefusedRequest.transaction do
      RefusedRequest.lease_connection.execute "LOCK TABLE refused_requests IN SHARE MODE"
      refusal = Thread.new { Source.find(@source.id).receive(Webhook.new(body: "hello")) }
      wait_until_blocked 1
      receipt = Thread.new { Source.find(@source.id).then { it.receive(it.sample(it.checker)) } }

      assert receipt.join(5), "the webhook waits"
      assert_instance_of Event, receipt.value
    end

    assert_equal 400, refusal.value.status
  end

  test "requests that arrive at the same moment leave no more than the limit" do
    stub_const(RefusedRequest, :KEPT, 3) do
      Array.new(6) { Thread.new { Source.find(@source.id).receive(Webhook.new(body: "hello")) } }.each(&:value)
    end

    assert_equal 3, RefusedRequest.count
  end

  test "two first webhooks at the same moment settle on one kind, and its name" do
    Source.delete_all
    webhooks = [ { "x-github-event" => "push" }, { "x-amz-sns-message-type" => "Notification" } ].map { |headers| Webhook.new(headers:, body: "{}") }

    10.times do
      first = Source.create!(name: Source::FIRST_NAME)
      receipts = []
      Source.transaction do
        Source.lock("FOR NO KEY UPDATE").find(first.id)
        receipts = webhooks.map { |webhook| Thread.new { Source.find(first.id).receive(webhook) } }
        wait_until_blocked receipts.size
      end
      receipts.each(&:value)

      assert_equal first.reload.sender.title, first.name
      Source.delete_all
    end
  end

  test "two copies of a webhook that arrive at the same moment make one delivery" do
    @source.update!(signature_check: nil)
    Connection.create!(source: @source, destination: Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello"))
    copies = []

    # The table lock stops both before either is in the database.
    Event.transaction do
      Event.lease_connection.execute "LOCK TABLE events IN SHARE MODE"
      copies = Array.new(2) { Thread.new { Source.find(@source.id).receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => "72d3162e" }, body: "{}")) } }
      wait_until_blocked copies.size
    end

    events = copies.map(&:value).sort_by(&:id)
    assert_equal [ nil, events.first.id ], events.map(&:repeat_of_id)
    assert_equal 1, Delivery.count
  end

  test "two presses of Send anyway at the same moment send a repeat once" do
    @source.update!(signature_check: nil)
    Connection.create!(source: @source, destination: Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello"))
    _, repeat = Array.new(2) { @source.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => "72d3162e" }, body: "{}")) }
    presses = []

    Event.transaction do
      Event.lock.find(repeat.id)
      presses = Array.new(2) { Thread.new { Event.find(repeat.id).send_anyway } }
      wait_until_blocked presses.size
    end

    assert_equal [ 0, 1 ], presses.map(&:value).sort
    assert_equal 1, repeat.deliveries.count
  end

  test "a secret that a person saves while another turns the check off is not kept" do
    paste = nil

    Source.transaction do
      stale = Source.find(@source.id)
      Source.find(@source.id).update!(signature_check: nil)
      paste = Thread.new { stale.paste_signing_secret("late") }
      wait_until_blocked 1
    end

    assert_not paste.value
    assert_nil @source.reload.signing_secret
  end

  private
    def signed_webhook
      Source::GithubSignature.sign(Webhook.new(body: "{}"), "right")
    end
end
