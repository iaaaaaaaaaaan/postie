require "test_helper"

class Source::ChecksTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  TOPIC = "arn:aws:sns:us-west-2:123456789012:deploys"

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "postie confirms a subscription of Amazon SNS in a job, at the address that it makes itself" do
    become "sns"
    message = confirmation("SubscribeURL" => "https://example.com/")

    assert_enqueued_with(job: ConfirmSubscriptionJob) { assert_answer 200, @source.receive(message) }
    check = @source.url_checks.sole
    assert_equal [ "sns", "POST", 200, true ], check.values_at(:kind, :request_method, :status, :passed)
    assert_equal "https://sns.us-west-2.amazonaws.com/?Action=ConfirmSubscription&Token=2336412f&TopicArn=arn%3Aaws%3Asns%3Aus-west-2%3A123456789012%3Adeploys", check.confirm_url
    assert_not_includes check.ciphertext_for(:confirm_url), "2336412f"
    assert_empty Event.all
  end

  test "postie visits no address for a confirmation without a topic of Amazon SNS" do
    become "sns"

    assert_no_enqueued_jobs do
      [ confirmation("TopicArn" => "arn:aws:sns:example.com/:123456789012:deploys"), confirmation("Token" => nil), Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: "hello") ].each do |message|
        assert_answer 400, @source.receive(message)
      end
    end
  end

  test "a message that someone unsubscribed is no event, and its token goes nowhere" do
    become "sns"

    assert_no_enqueued_jobs do
      assert_answer 200, @source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "UnsubscribeConfirmation" }, body: { "TopicArn" => TOPIC, "Token" => "2336412f" }.to_json))
    end
    assert_empty Event.all
    assert_equal [ "It says that the subscription to deploys ended, so nothing more comes from it.", nil ], @source.url_checks.sole.values_at(:note, :confirm_url)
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

  test "a first source answers the check of any sender, and its first event still says what sends to it" do
    Source.delete_all
    @source = Source.create!(name: Source::FIRST_NAME)

    assert_answer 200, @source.receive(confirmation)
    assert_nil @source.reload.kind
    @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    assert_equal "github", @source.reload.kind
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

    def confirmation(changed = {})
      body = { "Type" => "SubscriptionConfirmation", "TopicArn" => TOPIC, "Token" => "2336412f", "SubscribeURL" => "https://sns.us-west-2.amazonaws.com/?Action=ConfirmSubscription" }.merge(changed)
      Webhook.new(headers: { "content-type" => "text/plain; charset=UTF-8", "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: body.to_json)
    end

    def assert_answer(status, answer)
      assert_instance_of UrlCheck, answer
      assert_equal status, answer.status
    end
end
