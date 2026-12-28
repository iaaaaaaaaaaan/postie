require "test_helper"
require "test_helpers/sns_test_helper"

class Source::ChecksTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, SnsTestHelper

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "postie confirms a subscription of Amazon SNS in a job, at the address that it makes itself" do
    become "sns"
    message = confirmation(SubscribeURL: "https://example.com/")

    assert_enqueued_with(job: ConfirmSubscriptionJob) { assert_answer 200, @source.receive(message) }

    check = @source.url_checks.sole
    assert_equal [ "sns", "POST", 200, true ], check.values_at(:kind, :request_method, :status, :passed)
    assert_equal Source::SnsTopic.new(FakeAws::TOPIC).confirm_url("2336412f"), check.confirm_url
    assert_not_includes check.ciphertext_for(:confirm_url), "2336412f"
    assert_empty Event.all
  end

  test "postie confirms nothing that Amazon SNS did not sign, and keeps it as a refused request" do
    become "sns"
    forged = Webhook.new(headers: confirmation.headers, body: confirmation.body.sub("deploys", "another"))

    assert_no_enqueued_jobs { assert_equal 401, @source.receive(forged).status }

    assert_empty @source.url_checks + Event.all
    assert_equal [ 401, false ], @source.refused_requests.sole.values_at(:status, :passes)
  end

  test "a message that someone unsubscribed is no event, and its token goes nowhere" do
    become "sns"

    assert_no_enqueued_jobs { assert_answer 200, @source.receive(sns_webhook("UnsubscribeConfirmation")) }

    assert_empty Event.all
    note = "It says that the subscription to deploys ended, so nothing more comes from it."
    assert_equal [ note, nil ], @source.url_checks.sole.values_at(:note, :confirm_url)
  end

  test "a request that is no POST is no check, whatever its headers say" do
    become "sns"
    headers = { "x-amz-sns-message-type" => "SubscriptionConfirmation" }

    assert_equal 405, @source.receive(Webhook.new(request_method: "GET", headers:)).status
    assert_empty @source.url_checks
  end

  test "a source answers no check of another kind, and says whose it was" do
    assert_equal "This looks like Amazon SNS's check of the URL, which only an Amazon SNS source answers.", @source.receive(confirmation).reason

    assert_equal [ "sns", false ], @source.refused_requests.sole.then { [ it.check_of, it.passes ] }
    assert_empty @source.url_checks + Event.all
  end

  test "the check of a sender says what sends to the first source, and nobody else gets in after it" do
    Source.delete_all
    @source = Source.create!(name: Source::FIRST_NAME)

    assert_answer 200, @source.receive(confirmation)

    assert_equal [ "sns", "Amazon SNS" ], @source.reload.values_at(:kind, :name)
    assert_equal 401, @source.receive(Webhook.new(body: "{}")).status
    assert_empty Event.all
  end

  test "a first source answers no check without a signature, whatever sender its other headers name" do
    Source.delete_all
    @source = Source.create!(name: Source::FIRST_NAME)
    headers = confirmation.headers.merge("x-github-event" => "ping")

    refusal = @source.receive(Webhook.new(headers:, body: confirmation.body.sub("deploys", "another")))

    assert_equal 401, refusal.status
    assert_empty @source.url_checks
    assert_nil @source.reload.kind
  end

  test "the standing check is one by the sender that the source has now" do
    become "sns"
    @source.receive(confirmation)
    assert_equal "sns", @source.standing_url_check.kind

    become "github"
    assert_nil @source.standing_url_check
  end

  test "a source keeps its last 20 checks" do
    become "sns"

    stub_const(UrlCheck, :KEPT, 2) { 3.times { @source.receive(confirmation) } }

    assert_equal 2, @source.url_checks.count
  end

  private
    def become(kind)
      @source.update!(kind:)
    end

    def assert_answer(status, answer)
      assert_instance_of UrlCheck, answer
      assert_equal status, answer.status
    end
end
