require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/raw_server"

class ConfirmSubscriptionJobTest < ActiveJob::TestCase
  include EndpointTestHelper

  test "it visits the address once, and the check says so" do
    check = check_at(200)

    perform_enqueued_jobs
    ConfirmSubscriptionJob.perform_now(check.id)

    assert_equal [ [ "GET", "/?Action=ConfirmSubscription&Token=2336412f&TopicArn=arn%3Aaws%3Asns%3Aus-west-2%3A123456789012%3Adeploys" ] ], Array.new(@sns.requests.size) { @sns.requests.pop.then { [ it.method, it.path ] } }
    assert_equal [ true, nil, "It asked postie to confirm a subscription to deploys at AWS. postie confirmed it." ], check.reload.values_at(:passed, :confirm_url, :note)
  end

  { 403 => "answers no", 302 => "points to another address" }.each do |status, problem|
    test "it does not try again when AWS #{problem}" do
      check = check_at(status)

      perform_enqueued_jobs

      assert_equal 1, @sns.requests.size
      assert_no_enqueued_jobs
      assert_equal [ false, nil, "It asked postie to confirm a subscription to deploys at AWS. postie tried, and the answer was #{status}. Ask Amazon SNS to send the confirmation again." ], check.reload.values_at(:passed, :confirm_url, :note)
    end
  end

  test "it tries again when AWS has a problem" do
    check = check_at(503, 200)

    perform_enqueued_jobs
    assert check.reload.confirm_url
    perform_enqueued_jobs

    assert_equal [ 2, true, nil ], [ @sns.requests.size, *check.reload.values_at(:passed, :confirm_url) ]
  end

  test "it gives up after 5 tries" do
    check = check_at(200)
    @sns.stop

    5.times { perform_enqueued_jobs }

    assert_no_enqueued_jobs
    assert_equal [ false, nil, "It asked postie to confirm a subscription to deploys at AWS. postie tried, and got no answer. Ask Amazon SNS to send the confirmation again." ], check.reload.values_at(:passed, :confirm_url, :note)
  end

  {
    "is not HTTP" => "hello\r\n\r\n",
    "has a length that is no number" => "HTTP/1.1 200 OK\r\nContent-Length: many\r\n\r\n",
    "cannot be unpacked" => "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 5\r\n\r\nhello"
  }.each do |problem, answer|
    test "it gives up after 5 tries when the answer #{problem}" do
      server = answer_with(answer)
      check = check_at(at: server.url)

      5.times { perform_enqueued_jobs }

      assert_equal 5, server.clients.size
      assert_no_enqueued_jobs
      assert_equal [ false, nil ], check.reload.values_at(:passed, :confirm_url)
    ensure
      server.stop
    end
  end

  test "it gives up after 5 tries when a proxy refuses the connection" do
    proxy = answer_with("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
    ENV["http_proxy"] = proxy.url
    check = check_at(at: "https://sns.example.invalid")

    5.times { perform_enqueued_jobs }

    assert_equal 5, proxy.clients.size
    assert_no_enqueued_jobs
    assert_equal [ false, nil ], check.reload.values_at(:passed, :confirm_url)
  ensure
    ENV.delete("http_proxy")
    proxy.stop
  end

  test "a check whose job is lost is confirmed later, and once" do
    check = check_at(200)
    clear_enqueued_jobs

    2.times do
      travel 11.minutes
      UrlCheck.recover
      perform_enqueued_jobs
    end

    assert_equal 1, @sns.requests.size
    assert_performed_jobs 1
    assert_equal [ true, nil ], check.reload.values_at(:passed, :confirm_url)
  end

  test "a check whose job still tries gets no second one" do
    check_at(503)
    clear_enqueued_jobs
    travel 11.minutes
    UrlCheck.recover

    5.times do
      travel_to Time.zone.at(enqueued_jobs.sole[:at] || Time.current)
      UrlCheck.recover
      assert_enqueued_jobs 1
      perform_enqueued_jobs
    end

    assert_equal 5, @sns.requests.size
    assert_no_enqueued_jobs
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

    assert_empty @sns.requests
  end

  private
    def answer_with(bytes)
      RawServer.new do |client|
        client.gets("\r\n\r\n")
        client.write bytes
      end
    end

    def check_at(*answers, at: nil)
      @sns = start_endpoint { [ answers.many? ? answers.shift : answers.first, { "location" => "/elsewhere" }, [ "<ConfirmSubscriptionResponse/>" ] ] }
      topic = Source::SnsTopic.new("arn:aws:sns:us-west-2:123456789012:deploys")

      sources(:github).url_checks.create!(
        kind: "sns",
        request_method: "POST",
        status: 200,
        passed: true,
        note: "It asked postie to confirm a subscription to deploys at AWS.",
        confirm_url: "#{at || @sns.url}#{URI(topic.confirm_url("2336412f")).request_uri}"
      )
    end
end
