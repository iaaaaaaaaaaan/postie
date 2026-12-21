require "test_helper"
require "test_helpers/fake_sns"

class ConfirmSubscriptionJobTest < ActiveJob::TestCase
  setup { sources(:github).update!(kind: "sns") }
  teardown { @sns&.stop }

  test "it visits the address once, and the check says so" do
    check = check_at(200)

    perform_enqueued_jobs
    ConfirmSubscriptionJob.perform_now(check.id)

    assert_equal [ "GET /?Action=ConfirmSubscription&Token=2336412f&TopicArn=arn%3Aaws%3Asns%3Aus-west-2%3A123456789012%3Adeploys" ], Array.new(@sns.visits.size) { @sns.visits.pop }
    assert_equal [ true, nil, "It asked postie to confirm a subscription to deploys at AWS. postie confirmed it." ], check.reload.values_at(:passed, :confirm_url, :note)
  end

  { 403 => "answers no", 302 => "points to another address" }.each do |status, problem|
    test "it does not try again when AWS #{problem}" do
      check = check_at(status)

      perform_enqueued_jobs

      assert_equal 1, @sns.visits.size
      assert_no_enqueued_jobs
      assert_equal [ false, nil, "It asked postie to confirm a subscription to deploys at AWS. postie tried, and the answer was #{status}. Ask Amazon SNS to send the confirmation again." ], check.reload.values_at(:passed, :confirm_url, :note)
    end
  end

  test "it tries again when AWS has a problem" do
    check = check_at(503, 200)

    perform_enqueued_jobs
    assert check.reload.confirm_url
    perform_enqueued_jobs

    assert_equal [ 2, true, nil ], [ @sns.visits.size, *check.reload.values_at(:passed, :confirm_url) ]
  end

  test "it gives up after 5 tries" do
    check = check_at(200)
    @sns.stop

    5.times { perform_enqueued_jobs }

    assert_no_enqueued_jobs
    assert_equal [ false, nil, "It asked postie to confirm a subscription to deploys at AWS. postie tried, and got no answer. Ask Amazon SNS to send the confirmation again." ], check.reload.values_at(:passed, :confirm_url, :note)
  end

  test "it sends no request to the metadata service of a cloud, nor tries again" do
    metadata_service do |service|
      check = check_at(200, at: service.url)

      perform_enqueued_jobs

      assert_equal "", service.connection
      assert_no_enqueued_jobs
      assert_equal [ false, nil, "It asked postie to confirm a subscription to deploys at AWS. postie sends no request to localhost, which is at 127.0.0.1, the metadata service of a cloud." ],
        check.reload.values_at(:passed, :confirm_url, :note)
    end
  end

  test "it leaves a check that is gone" do
    check = check_at(200)
    check.destroy!

    perform_enqueued_jobs

    assert_empty @sns.visits
  end

  private
    def check_at(*answers, at: nil)
      @sns = FakeSns.new(*answers)
      Rails.configuration.x.sns.fake_url = at || @sns.url
      body = { TopicArn: "arn:aws:sns:us-west-2:123456789012:deploys", Token: "2336412f" }.to_json
      sources(:github).receive(Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body:))
      sources(:github).url_checks.sole
    ensure
      Rails.configuration.x.sns.fake_url = nil
    end
end
