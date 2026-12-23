require "test_helper"
require "test_helpers/slack_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class DeliveryJobTest < ActiveJob::TestCase
  include SlackTestHelper, EndpointTestHelper
  include QueueTestHelper

  NO_MATCH = "Skipped at Only continue if: the event did not match its rules, so postie sent nothing."

  setup { freeze_time }

  test "a message that Slack accepts is delivered" do
    slack = start_slack

    delivery = deliver_to "#{slack.url}/services/deploys", transform: sending("Hello")

    assert_equal [ "delivered", nil, Time.current ], [ delivery.status, delivery.last_error, delivery.delivered_at ]
    assert_equal({ "text" => "Hello" }, slack.messages.pop(true))
    assert_empty slack.messages
  end

  test "the deepest body that postie takes goes on to an endpoint" do
    site = start_endpoint
    body = '{"a":' * 90 + "1" + "}" * 90
    event = sources(:github).receive(Webhook.new(body:))
    transform = { "mode" => "javascript", "code" => "return { body: { event: body } }" }
    delivery = event.deliveries.create!(connection: Connection.create!(source: sources(:github), destination: forward(url: site.url), transform:))

    DeliveryJob.perform_now(delivery.id)

    assert_equal "delivered", delivery.reload.status
    assert_equal %({"event":#{body}}), site.requests.pop(true).body
  end

  test "an event that the flow does not send is skipped" do
    slack = start_slack

    delivery = deliver_to "#{slack.url}/services/deploys", transform: skipping

    assert_equal [ "skipped", NO_MATCH, nil, nil ], delivery.values_at(:status, :skip_reason, :last_error, :delivered_at)
    assert_empty slack.messages
    assert_empty Attempt.all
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
      assert_empty Attempt.all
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

  [ 201, 204, 400, 404 ].each do |status|
    test "a message that Slack answers with #{status} fails" do
      slack = start_slack

      delivery = deliver_to "#{slack.url}/status/#{status}"

      assert_failed(/\ASlack answered #{status}\b/, delivery)
      assert_equal 1, slack.messages.size
    end
  end

  [ 429, 500 ].each do |status|
    test "a message that Slack answers with #{status} is retried" do
      slack = start_slack

      delivery = deliver_to "#{slack.url}/status/#{status}"

      assert_retried "Slack answered #{status} no_service", delivery
      assert_equal 1, slack.messages.size
    end
  end

  test "a retried message goes to Slack again a minute later, and has no error once Slack takes it" do
    slack = start_slack_answering [ 500, {}, [ "busy" ] ]
    delivery = deliver_to "#{slack.url}/services/deploys"
    assert_retried "Slack answered 500 busy", delivery

    travel 59.seconds
    run_due_jobs
    assert_equal 1, slack.messages.size

    travel 1.second
    run_due_jobs
    assert_equal [ "delivered", nil, Time.current ], delivery.reload.values_at(:status, :last_error, :delivered_at)
    assert_equal 2, slack.messages.size
  end

  test "a retried delivery that the flow no longer sends is skipped, without the answer of Slack" do
    slack = start_slack_answering [ 500, {}, [ "busy" ] ]
    delivery = deliver_to "#{slack.url}/services/deploys"
    delivery.connection.update!(transform: skipping)

    travel 1.minute
    run_due_jobs

    assert_equal [ "skipped", NO_MATCH, nil ], delivery.reload.values_at(:status, :skip_reason, :last_error)
    assert_equal 1, slack.messages.size
    assert_equal [ 500 ], delivery.attempts.map(&:response_code)
  end

  test "each try keeps the request that went out, when, for how long, and the answer" do
    answers = [ [ 503, {}, [ "busy\ntry later" ] ], [ 200, {}, [ "ok" ] ] ]
    slack = start_slack do
      travel 2.seconds
      sleep 0.05
      answers.shift
    end
    delivery = deliver_to "#{slack.url}/services/deploys", transform: sending("Before")
    first_at = delivery.created_at
    delivery.connection.update!(transform: sending("After"))

    travel 1.minute
    second_at = Time.current
    run_due_jobs

    assert_equal [ "delivered", second_at + 2.seconds ], delivery.reload.values_at(:status, :delivered_at)
    assert_equal [
      [ first_at, '{"text":"Before"}', 503, "busy\ntry later", nil ],
      [ second_at, '{"text":"After"}', 200, "ok", nil ]
    ], delivery.attempts.map { it.values_at(:sent_at, :request_body, :response_code, :response_body, :error) }
    delivery.attempts.each { assert_includes 50...2000, it.duration }
  end

  {
    "an event with a null character" => [ { body: '{"note":"a\u0000b"}' }, 200, "ok" ],
    "an answer that PostgreSQL refuses" => [ {}, 200, "caf\xE9\0 ok".b ],
    "a huge answer that PostgreSQL refuses" => [ {}, 200, "caf\xE9\0 ok".b * 100_000 ],
    "a busy answer that PostgreSQL refuses" => [ {}, 503, "caf\xE9\0 busy".b ]
  }.each do |problem, (event, status, answer)|
    test "Slack takes a message once, with #{problem}" do
      slack = start_slack_answering [ status, {}, [ answer ] ]
      delivery = deliver_to "#{slack.url}/services/deploys", transform: sending("Hello ", path: "body.note"), **event

      travel 5.minutes + 1.second
      Delivery.recover
      run_due_jobs

      assert delivery.reload.delivered?
      assert_equal (status == 200 ? [ 200 ] : [ status, 200 ]), delivery.attempts.map(&:response_code)
      assert_equal delivery.attempts.size, slack.messages.size
    end
  end

  test "Slack takes a message once when the database refuses its attempt" do
    Attempt.lease_connection.add_check_constraint :attempts, "false", name: "refused"
    slack = start_slack
    delivery = nil

    log = capture_log { delivery = deliver_to "#{slack.url}/services/deploys" }
    assert delivery.delivered?

    travel 5.minutes + 1.second
    Delivery.recover
    run_due_jobs

    assert_equal 1, slack.messages.size
    assert_empty delivery.attempts
    assert_match "The attempt of delivery #{delivery.id} was not kept: ActiveRecord::CheckViolation", log
    assert_no_match "Failing row", log
  end

  test "a delivery keeps its newest 12 tries, and 16 KB of each body" do
    slack = start_slack { [ 429, { "retry-after" => "2" }, [ "✓✗" * 10_000 ] ] }
    delivery = deliver_to "#{slack.url}/services/deploys", transform: sending("←→" * 10_000)

    14.times do
      travel 2.seconds
      run_due_jobs
    end

    assert_equal 15, slack.messages.size
    assert_equal (3..14).map { delivery.created_at + (2 * it).seconds }, delivery.attempts.map(&:sent_at)
    delivery.attempts.each do |attempt|
      assert_match(/\A{"text":"(←→)+←?\n\[postie kept only the first 16 KB\.\]\z/, attempt.request_body)
      assert_match(/\A(✓✗)+✓?\n\[postie kept only the first 16 KB\.\]\z/, attempt.response_body)
      [ attempt.request_body, attempt.response_body ].each { assert_includes 16_380..16_384, it.bytesize }
    end
  end

  test "an attempt keeps 2 KB of its request line and of each header" do
    slack = start_slack
    attempt = deliver_to("#{slack.url}/services/deploys", transform: sending("Hello")).attempts.sole

    attempt.update!(request_line: "POST https://example.com/#{"é" * 2_000}", request_headers: { "x-a" => "é" * 500_000, "x-b" => "b" })

    assert_equal "b", attempt.reload.request_headers["x-b"]
    [ attempt.request_line, attempt.request_headers["x-a"] ].each do |kept|
      assert_includes 2_046..2_048, kept.bytesize
      assert_operator kept, :end_with?, "é…"
    end
  end

  [ "/", "\\/", "%2F", "%2f" ].each do |slash|
    test "no attempt has the webhook path, which Slack repeats with #{slash}" do
      path = "/services/T000/B000/secret"
      repeated = path.gsub("/") { slash }
      slack = start_slack { [ 400, {}, [ "#{repeated} #{"a" * (16.kilobytes - 80)}#{repeated * 20}" ] ] }

      delivery = deliver_to "#{slack.url}#{path}", transform: sending("Posted to #{path}")

      assert_equal "Posted to #{path}", slack.messages.pop(true).fetch("text")
      assert_match(/\A\[FILTERED\] a(\[FILTERED\])+.*\n\[postie kept/, delivery.attempts.sole.response_body.squeeze("a"))
      assert_equal '{"text":"Posted to [FILTERED]"}', delivery.attempts.sole.request_body

      unreadable = deliver_to_server_answering("#{slash}services#{slash}deploys\r\n\r\n")
      assert_failed(/\AThe request to Slack failed\. .*\[FILTERED\]/, unreadable)

      assert_no_match(/T000|B000|secret|deploys/, Attempt.all.to_json)
    end
  end

  {
    "120" => 120.seconds,
    "0" => 1.second,
    "10800" => 3.hours,
    nil => 1.minute,
    "1.5" => 1.minute,
    "-1" => 1.minute,
    "Wed, 13 Jan 2027 07:28:00 GMT" => 1.minute,
    "259200" => 3.days,
    "259201" => 1.minute
  }.each do |retry_after, wait|
    test "a message that Slack limits with Retry-After #{retry_after.inspect} goes again after #{wait.inspect}" do
      slack = start_slack_answering [ 429, { "retry-after" => retry_after }.compact, [ "rate_limited" ] ]
      delivery = deliver_to "#{slack.url}/services/deploys"

      travel wait - 1.second
      run_due_jobs
      assert_equal 1, slack.messages.size

      travel 1.second
      run_due_jobs
      assert_equal 2, slack.messages.size
      assert delivery.reload.delivered?
    end
  end

  test "a job that runs before the next attempt sends nothing" do
    slack = start_slack_answering [ 429, { "retry-after" => "60" }, [ "rate_limited" ] ]
    delivery = deliver_to "#{slack.url}/services/deploys"

    travel 59.seconds
    DeliveryJob.perform_now(delivery.id)
    assert_equal 1, slack.messages.size
    assert_retried "Slack answered 429 rate_limited", delivery.reload, after: 1.second

    travel 1.second
    run_due_jobs
    assert_equal 2, slack.messages.size
    assert delivery.reload.delivered?
  end

  test "a message that Slack keeps refusing goes again after 1, 1, 2, 4, 8, 16, then 30 minutes, until postie gives up after 3 days" do
    slack = start_slack { [ 503, {}, [ "unavailable" ] ] }
    delivery = deliver_to "#{slack.url}/services/deploys"

    [ 1, 1, 2, 4, 8, 16, 30, 30 ].each do |minutes|
      sent = slack.messages.size
      assert_retried "Slack answered 503 unavailable", delivery.reload, after: minutes.minutes

      travel minutes.minutes - 1.second
      run_due_jobs
      assert_equal sent, slack.messages.size

      travel 1.second
      run_due_jobs
      assert_equal sent + 1, slack.messages.size
    end

    travel_to delivery.created_at + 3.days - 30.minutes
    run_due_jobs
    assert_equal [ "pending", delivery.created_at + 3.days ], delivery.reload.values_at(:status, :next_attempt_at)

    travel_to delivery.next_attempt_at
    run_due_jobs
    assert_failed "postie gave up after 3 days. Slack answered 503 unavailable", delivery.reload
    assert_equal 11, slack.messages.size
  end

  test "a delivery whose job runs more than 3 days late fails without a message" do
    slack = start_slack
    connection = connect(sources(:github), "#{slack.url}/services/deploys")
    sources(:github).events.create!(headers: {}, body: "{}")

    travel 3.days + 1.second
    run_due_jobs

    assert_failed "postie gave up after 3 days.", Delivery.find_by!(connection:)
    assert_empty slack.messages
  end

  test "a retried delivery whose next job runs more than 3 days late fails with the last answer, without another message" do
    slack = start_slack_answering [ 500, {}, [ "busy" ] ]
    delivery = deliver_to "#{slack.url}/services/deploys"

    travel 3.days + 1.second
    run_due_jobs

    assert_failed "postie gave up after 3 days. Slack answered 500 busy", delivery.reload
    assert_equal 1, slack.messages.size
  end

  test "a redirect fails, and nothing follows it" do
    slack = start_slack { |env| [ 302, { "location" => "http://#{env["HTTP_HOST"]}/elsewhere" }, [] ] }

    delivery = deliver_to "#{slack.url}/services/deploys"

    assert_failed "Slack answered 302", delivery
    assert_equal 1, slack.messages.size
  end

  test "a failed delivery has the answer, without what the database refuses" do
    slack = start_slack { [ 400, {}, [ "caf\xE9\0 é".b ] ] }

    assert_failed "Slack answered 400 caf� é", deliver_to("#{slack.url}/services/deploys")
  end

  { 404 => :assert_failed, 503 => :assert_retried }.each do |status, assertion|
    test "a delivery that Slack answers with #{status} has no webhook URL" do
      slack = start_slack { |env| [ status, {}, [ "http://#{env["HTTP_HOST"]}#{env["PATH_INFO"]} and #{env["PATH_INFO"]}" ] ] }

      delivery = deliver_to "#{slack.url}/services/secret"

      send assertion, "Slack answered #{status} #{slack.url}[FILTERED] and [FILTERED]", delivery
    end
  end

  test "a message that Slack does not answer in time is retried" do
    gate = Queue.new
    slack = start_slack { [ 200, {}, [ gate.pop(timeout: 5).to_s ] ] }

    stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 0.1 }) do
      assert_retried "Slack did not answer in time.", deliver_to("#{slack.url}/services/deploys")
    end
    assert_no_answer
  ensure
    gate << "ok"
  end

  test "a refused connection is retried" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.local_address.ip_port
    server.close

    assert_retried(/\AThe request to Slack failed\. .*Connection refused/, deliver_to("http://127.0.0.1:#{port}/services/deploys"))
    assert_no_answer
  end

  test "a host that does not exist is retried" do
    assert_retried(/\AThe request to Slack failed\. .*nowhere\.invalid/, deliver_to("http://nowhere.invalid/services/deploys"))
    assert_no_answer
  end

  test "a message to the metadata service of a cloud fails at once, and is not retried" do
    metadata_service do |service|
      delivery = deliver_to "#{service.url.sub("localhost", "127.0.0.1")}/latest/meta-data/"

      assert_failed "The request to Slack failed. postie sends no request to 127.0.0.1, the metadata service of a cloud.", delivery
    end
  end

  test "a message to a name that leads to the metadata service of a cloud fails at once, and sends it not a byte" do
    metadata_service do |service|
      delivery = deliver_to "#{service.url}/latest/meta-data/"

      assert_failed "The request to Slack failed. postie sends no request to localhost, which is at 127.0.0.1, the metadata service of a cloud.", delivery
      assert_equal "", service.connection
    end
  end

  test "a connection that closes without an answer is retried" do
    assert_retried "The request to Slack failed. end of file reached", deliver_to_server_answering("")
  end

  test "a TLS error fails" do
    slack = start_slack

    assert_failed(/\AThe request to Slack failed\. .*SSL/, deliver_to("#{slack.url.sub("http:", "https:")}/services/deploys"))
  end

  [ "hello\r\n\r\n", "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 5\r\n\r\nhello" ].each do |answer|
    test "the answer #{answer.inspect} fails" do
      assert_failed(/\AThe request to Slack failed\. /, deliver_to_server_answering(answer))
    end
  end

  test "a delivery whose job was lost goes to Slack once, after its attempt is more than 5 minutes past" do
    slack = start_slack
    connect sources(:github), "#{slack.url}/services/deploys"
    sources(:github).events.create!(headers: {}, body: "{}")
    clear_enqueued_jobs

    travel 5.minutes
    Delivery.recover
    run_due_jobs
    assert_empty slack.messages

    travel 1.second
    2.times { Delivery.recover }
    run_due_jobs
    assert_equal 1, slack.messages.size
    assert Delivery.sole.delivered?
  end

  test "recovery gives a job only to each pending delivery more than 5 minutes past its attempt" do
    connect sources(:github), "http://127.0.0.1:1/services/deploys"
    lost, ended, waiting = 3.times.map { sources(:github).events.create!(headers: {}, body: "{}").deliveries.sole }
    ended.update!(status: :failed)
    waiting.update!(next_attempt_at: 1.minute.from_now)
    clear_enqueued_jobs

    travel 5.minutes + 1.second
    Delivery.recover

    assert_equal [ [ lost.id ] ], enqueued_jobs.map { it[:args] }
  end

  test "recovery goes on with the other deliveries when the event of one expires meanwhile" do
    connect sources(:github), "http://127.0.0.1:1/services/deploys"
    first, expiring, last = [ 1.minute.ago, 91.days.ago, 1.minute.ago ].map { sources(:github).events.create!(headers: {}, body: "{}", created_at: it).deliveries.sole }
    clear_enqueued_jobs

    travel 5.minutes + 1.second
    ActiveSupport::Notifications.subscribed(->(*) { Event.expire }, "enqueue.active_job") { Delivery.recover }

    assert_not Delivery.exists?(expiring.id)
    assert_equal [ first.id, last.id ], enqueued_jobs.flat_map { it[:args] } - [ expiring.id ]
  end

  test "an event too large to transform fails in words, and postie neither loads it nor sends it" do
    slack = start_slack
    connect sources(:github), "#{slack.url}/services/deploys"
    body = %({"note":"#{"x" * (2.kilobytes - 11)}"})
    event = sources(:github).events.create!(headers: {}, body:)

    stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) do
      assert_no_queries_match(/SELECT "events"\.\*/) { run_due_jobs }
    end

    assert_failed "The event is too large to transform. It has 2 KB, and a transform takes up to 1 KB.", event.deliveries.sole
    assert_empty slack.messages
    assert_equal body, event.reload.body
  end

  test "an event of the largest size that postie transforms is delivered" do
    slack = start_slack

    delivery = stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) do
      deliver_to "#{slack.url}/services/deploys", body: %({"note":"#{"x" * (1.kilobyte - 11)}"})
    end

    assert delivery.delivered?
    assert_equal 1, slack.messages.size
  end

  # Slack takes its deliveries in a line, so an endpoint without a rate gets these.
  test "a large event goes to a job that delivers one at a time, also when it goes again and when it is recovered" do
    site = start_endpoint { [ 503, {}, [ "unavailable" ] ] }
    Connection.create!(source: sources(:github), destination: forward(url: site.url), transform: Transform.starter("http"))

    stub_const(Transform, :LARGE_EVENT, 1.kilobyte) do
      [ "{}", %({"note":"#{"x" * 1.kilobyte}"}) ].each { sources(:github).events.create!(headers: {}, body: it) }
      assert_equal [ DeliveryJob, LargeDeliveryJob ], enqueued_jobs.map { it[:job] }

      run_due_jobs
      assert_equal [ DeliveryJob, LargeDeliveryJob ], enqueued_jobs.map { it[:job] }

      clear_enqueued_jobs
      travel 6.minutes + 1.second
      Delivery.recover
      assert_equal [ DeliveryJob, LargeDeliveryJob ], enqueued_jobs.map { it[:job] }
    end

    assert_equal [ 1, LargeDeliveryJob.new(1).concurrency_key ], [ LargeDeliveryJob.concurrency_limit, LargeDeliveryJob.new(2).concurrency_key ]
  end

  test "the bytes of its body tell whether an event is large, so its job and its transform agree" do
    slack = start_slack
    connect sources(:github), "#{slack.url}/services/deploys", transform: { "mode" => "javascript", "code" => "return { text: String('x'.repeat(40_000_000).length) }" }
    # A < takes 7 bytes in the code that carries the envelope, and the spaces between values none.
    bodies = [ %({"note":"#{"<" * 600.kilobytes}"}), %({"note":#{" " * 1.megabyte}"x"}) ]

    small, large = bodies.map { sources(:github).events.create!(headers: {}, body: it).deliveries.sole }
    assert_equal [ DeliveryJob, LargeDeliveryJob ], enqueued_jobs.map { it[:job] }
    run_due_jobs

    assert_failed "The transform needed more than 32 MB.", small.reload
    assert large.reload.delivered?
    assert_equal [ "40000000" ], texts_sent_to(slack)
  end

  test "an event of more than 8 MB goes out, to an endpoint as it came and to Slack with what the flow reads of it" do
    site, slack = start_endpoint, start_slack
    Connection.create!(source: sources(:github), destination: forward(url: site.url), transform: Transform.starter("http"))
    connect sources(:github), "#{slack.url}/services/deploys", transform: sending("Order ", { path: "body.order" }, ": ", { path: "body.items.length" }, " items")
    body = %({ "order": 42, "total": 1.0, "items": [#{Array.new(90_000) { %({"sku":"SKU-#{it}","note":"#{"x" * 80}"}) }.join(",")}] })
    assert_operator body.bytesize, :>, 8.megabytes

    event = sources(:github).events.create!(headers: {}, body:)
    run_due_jobs

    assert_equal %w[ delivered delivered ], event.deliveries.order(:id).map(&:status)
    assert_equal body, site.requests.pop(true).body
    assert_equal [ "Order 42: 90000 items" ], texts_sent_to(slack)
  end

  test "a text webhook as large as postie takes goes out, though postie keeps it as longer JSON" do
    site = start_endpoint
    Connection.create!(source: sources(:github), destination: forward(url: site.url), transform: Transform.starter("http"))
    row = %(1001,"Blue cotton shirt, ""slim fit""",19.99\n)
    csv = (row * (Webhook::MAX_BODY_SIZE / row.bytesize + 1)).byteslice(0, Webhook::MAX_BODY_SIZE)

    event = sources(:github).receive(Webhook.new(headers: { "content-type" => "text/plain" }, body: csv))
    assert_operator event.body.bytesize, :>, Webhook::MAX_BODY_SIZE
    run_due_jobs

    assert_equal "delivered", event.deliveries.sole.status, event.deliveries.sole.last_error
    assert_equal csv, site.requests.pop(true).body
  end

  test "a flow that sends the event as it is to a queue sends the JSON that it writes, which fits where the body as it came would not" do
    endpoint = start_endpoint
    queue = Destination::Sqs.create!(name: "orders", queue_url: "#{endpoint.url}/123456789012/orders", access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY")
    Connection.create!(source: sources(:github), destination: queue, transform: Transform.starter("sqs"))
    order = { "id" => "ord_1", "items" => Array.new(24_000) { { "sku" => "SKU-#{it}", "name" => "Café crème" } } }

    [ JSON.pretty_generate(order), JSON.generate(order, ascii_only: true) ].each do |body|
      assert_operator body.bytesize, :>, Destination::Sqs::SIZE
      assert_operator JSON.generate(order).bytesize, :<, Destination::Sqs::SIZE - 1.kilobyte

      event = sources(:github).events.create!(headers: {}, body:)
      run_due_jobs

      assert_equal "delivered", event.deliveries.sole.status, event.deliveries.sole.last_error
      assert_equal JSON.generate(order), JSON.parse(endpoint.requests.pop(true).body)["MessageBody"]
    end
  end

  test "a large event in the line of a destination waits while another large event is on its way" do
    slack = start_slack
    connect sources(:github), "#{slack.url}/services/deploys"
    other = ActiveRecord::Base.connection_db_config.then { it.adapter_class.new(it.configuration_hash) }

    stub_const(Transform, :LARGE_EVENT, 1.kilobyte) do
      sources(:github).events.create!(headers: {}, body: %({"note":"#{"x" * 1.kilobyte}"}))
      other.execute("SELECT pg_advisory_lock(#{Delivery::LARGE_TURN})")
      jobs = Thread.new { run_due_jobs }

      assert_nil jobs.join(1)
      assert_empty slack.messages
      other.execute("SELECT pg_advisory_unlock(#{Delivery::LARGE_TURN})")
      assert jobs.join(10)
    end
    assert_equal [ "Hello" ], texts_sent_to(slack)
  ensure
    other&.disconnect!
  end

  test "a delivery that ended is not sent again" do
    slack = start_slack
    delivery = deliver_to "#{slack.url}/services/deploys"

    DeliveryJob.perform_now(delivery.id)

    assert_equal 1, slack.messages.size
  end

  private
    def deliver_to(url, transform: sending("Hello"), body: "{}")
      destination = Destination::Slack.new(name: "deploys", webhook_url: url).tap { it.save!(validate: false) }
      connection = Connection.new(source: sources(:github), destination:, transform:).tap { it.save!(validate: false) }

      perform_enqueued_jobs(at: Time.current) do
        sources(:github).events.create!(headers: {}, body:)
      end

      Delivery.find_by!(connection:)
    end

    def skipping
      sending("Hello").tap { it["steps"].unshift("id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.missing", "fns" => [] }, "op" => "is not empty" } ]) }
    end

    def deliver_to_server_answering(answer)
      server = TCPServer.new("127.0.0.1", 0)
      thread = Thread.new do
        client = server.accept
        head = client.gets("\r\n\r\n")
        client.read(head[/^content-length: *(\d+)/i, 1].to_i)
        client.write answer
        client.close
      end

      deliver_to("http://127.0.0.1:#{server.local_address.ip_port}/services/deploys")
    ensure
      server.close
      thread.join
    end

    def start_slack_answering(answer)
      answers = [ answer ]
      start_slack { answers.shift || [ 200, {}, [ "ok" ] ] }
    end

    def assert_failed(error, delivery)
      assert_equal [ "failed", nil ], [ delivery.status, delivery.delivered_at ]
      assert_error error, delivery
    end

    def assert_retried(error, delivery, after: 1.minute)
      assert_equal [ "pending", nil, after.from_now ], [ delivery.status, delivery.delivered_at, delivery.next_attempt_at ]
      assert_error error, delivery
    end

    def assert_error(error, delivery)
      attempt = delivery.attempts.last
      answer = [ "Slack answered", attempt.response_code, attempt.response_body.presence ].compact.join(" ") if attempt&.response_code
      shown = [ delivery.last_error, answer, attempt&.error ].compact.join(" ")

      error.is_a?(Regexp) ? assert_match(error, shown) : assert_equal(error, shown)
    end

    def assert_no_answer
      assert_equal [ '{"text":"Hello"}', nil, nil ], Attempt.sole.values_at(:request_body, :response_code, :response_body)
      assert Attempt.sole.error.present?
    end
end
