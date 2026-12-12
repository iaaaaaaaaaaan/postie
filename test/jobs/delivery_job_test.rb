require "test_helper"
require "test_helpers/slack_test_helper"

class DeliveryJobTest < ActiveJob::TestCase
  include SlackTestHelper

  test "a message that Slack accepts is delivered" do
    freeze_time
    slack = start_slack

    delivery = deliver_to "#{slack.url}/services/deploys", transform: sending("Hello")

    assert_equal [ "delivered", nil, Time.current ], [ delivery.status, delivery.last_error, delivery.delivered_at ]
    assert_equal({ "text" => "Hello" }, slack.messages.pop(true))
    assert_empty slack.messages
  end

  test "an event that the flow does not send is skipped" do
    slack = start_slack
    transform = sending("Hello").tap { it["steps"].unshift("id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.missing", "fns" => [] }, "op" => "is not empty" } ]) }

    delivery = deliver_to "#{slack.url}/services/deploys", transform: transform

    assert_equal [ "skipped", nil, nil ], [ delivery.status, delivery.last_error, delivery.delivered_at ]
    assert_empty slack.messages
  end

  {
    "an empty message" => [ sending("", path: "body.missing"), "Slack needs text, and the text is empty." ],
    "a message too long for Slack" => [ sending("a" * 40_001), "Slack takes at most 40,000 characters." ],
    "a flow that postie refuses" => [ { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "code" } ] }, '"code" is not a step. A step is filter, route or send.' ]
  }.each do |problem, (transform, error)|
    test "#{problem} fails" do
      slack = start_slack

      assert_failed error, deliver_to("#{slack.url}/services/deploys", transform:)
      assert_empty slack.messages
    end
  end

  test "a run whose result postie cannot read fails, and is not left pending" do
    slack = start_slack
    unreadable = "#{Transform::SOURCE};\nfunction postieRun() { return JSON.stringify({ status: \"send\", payload: { text: \"\\ud83c\" } }) }"

    stub_const(Transform, :SOURCE, unreadable) do
      assert_failed "The transform gave a result that postie cannot read.", deliver_to("#{slack.url}/services/deploys")
    end
    assert_empty slack.messages
  end

  [ 201, 204, 400, 404, 429, 500 ].each do |status|
    test "a message that Slack answers with #{status} fails" do
      slack = start_slack

      delivery = deliver_to "#{slack.url}/status/#{status}"

      assert_failed(/\ASlack answered #{status}\b/, delivery)
      assert_equal 1, slack.messages.size
    end
  end

  test "a redirect fails, and nothing follows it" do
    slack = start_slack { |env| [ 302, { "location" => "http://#{env["HTTP_HOST"]}/elsewhere" }, [] ] }

    delivery = deliver_to "#{slack.url}/services/deploys"

    assert_failed "Slack answered 302", delivery
    assert_equal 1, slack.messages.size
  end

  test "a failed delivery has the start of the answer, without what the database refuses" do
    slack = start_slack { [ 400, {}, [ "caf\xE9\0 é ".b + "a" * 100_000 ] ] }

    delivery = deliver_to "#{slack.url}/services/deploys"

    assert_failed(/\ASlack answered 400 caf� é a+\.\.\.\z/, delivery)
    assert_operator delivery.last_error.size, :<=, 300
  end

  test "a failed delivery has no webhook URL" do
    slack = start_slack { |env| [ 404, {}, [ "http://#{env["HTTP_HOST"]}#{env["PATH_INFO"]} and #{env["PATH_INFO"]}" ] ] }

    delivery = deliver_to "#{slack.url}/services/secret"

    assert_failed "Slack answered 404 #{slack.url}[FILTERED] and [FILTERED]", delivery
  end

  test "a message that Slack does not answer in time fails" do
    gate = Queue.new
    slack = start_slack { [ 200, {}, [ gate.pop(timeout: 5).to_s ] ] }

    stub_const(Destination::Slack, :TIMEOUTS, { read_timeout: 0.1 }) do
      assert_failed "Slack did not answer in time.", deliver_to("#{slack.url}/services/deploys")
    end
  ensure
    gate << "ok"
  end

  test "a refused connection fails" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.local_address.ip_port
    server.close

    assert_failed(/\AThe request to Slack failed\. .*Connection refused/, deliver_to("http://127.0.0.1:#{port}/services/deploys"))
  end

  test "a host that does not exist fails" do
    assert_failed(/\AThe request to Slack failed\. .*nowhere\.invalid/, deliver_to("http://nowhere.invalid/services/deploys"))
  end

  test "a TLS error fails" do
    slack = start_slack

    assert_failed(/\AThe request to Slack failed\. .*SSL/, deliver_to("#{slack.url.sub("http:", "https:")}/services/deploys"))
  end

  [ "hello\r\n\r\n", "", "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 5\r\n\r\nhello" ].each do |answer|
    test "the answer #{answer.inspect} fails" do
      server = TCPServer.new("127.0.0.1", 0)
      thread = Thread.new do
        client = server.accept
        client.readpartial(10_000)
        client.write answer
        client.close
      end

      assert_failed(/\AThe request to Slack failed\. /, deliver_to("http://127.0.0.1:#{server.local_address.ip_port}/services/deploys"))
    ensure
      server.close
      thread.join
    end
  end

  test "a delivery that ended is not sent again" do
    slack = start_slack
    delivery = deliver_to "#{slack.url}/services/deploys"

    DeliveryJob.perform_now(delivery.id)

    assert_equal 1, slack.messages.size
  end

  private
    def deliver_to(url, transform: sending("Hello"))
      destination = Destination::Slack.new(name: "deploys", webhook_url: url).tap { it.save!(validate: false) }
      connection = Connection.new(source: sources(:github), destination:, transform:).tap { it.save!(validate: false) }

      perform_enqueued_jobs do
        sources(:github).events.create!(headers: {}, body: "{}")
      end

      Delivery.find_by!(connection:)
    end

    def assert_failed(error, delivery)
      assert_equal [ "failed", nil ], [ delivery.status, delivery.delivered_at ]
      error.is_a?(Regexp) ? assert_match(error, delivery.last_error) : assert_equal(error, delivery.last_error)
    end
end
