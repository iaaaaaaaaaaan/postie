require "test_helper"

class Source::IntakeTest < ActiveSupport::TestCase
  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "an event keeps how the webhook arrived, what it is called, its topic and the id of its sender" do
    freeze_time
    webhook = Webhook.new(query_string: "a=1", headers: { "x-shopify-topic" => "orders/create", "x-shopify-webhook-id" => "72d3162e" }, body: '{"name":"#1003"}')

    event = @source.receive(webhook)

    assert_equal Event.sole, event
    assert_equal [ "POST", "a=1", "orders/create · #1003", "orders/create", "72d3162e", nil, nil ],
      event.values_at(:request_method, :query_string, :name, :topic, :sender_id, :signature_check, :refused_at)
    assert_empty RefusedRequest.all
  end

  test "an event holds the JSON of a GitHub webhook that came as a form" do
    body = URI.encode_www_form(payload: '{"action":"opened"}')
    webhook = Webhook.new(headers: { "content-type" => "application/x-www-form-urlencoded", "x-github-event" => "issues" }, body:)

    event = @source.receive(webhook)

    assert_equal [ "issues · opened", "payload", '{"action":"opened"}', body ], event.values_at(:name, :read_as, :body, :raw_body)
  end

  test "the webhook lets go of the payload of its body before the event is stored, so a later field parses it again" do
    webhook = Webhook.new(headers: { "x-github-event" => "issues" }, body: '{"action":"opened"}')

    assert_equal 1, parses_of(webhook.body) { @source.receive(webhook) }
    assert_equal 1, parses_of(webhook.body) { assert_equal "opened", webhook.fields["action"] }
  end

  test "an event is stored before it is answered" do
    event = @source.receive(Webhook.new(body: "{}"))
    event.answered

    assert_operator event.reload.created_at, :<=, event.stored_at
    assert_operator event.stored_at, :<=, event.answered_at
  end

  test "a source without a check takes any signature" do
    assert_instance_of Event, @source.receive(Webhook.new(headers: { "x-hub-signature-256" => "sha256=00" }, body: "{}"))
  end

  test "an event says which check it passed" do
    @source.update!(signature_check: "github")

    assert_equal "github", @source.receive(@source.sample(Source::Kind.find("github"))).signature_check
  end

  {
    "another method" => [ { request_method: "PUT", body: "hello" }, 405, "Send the webhook with POST." ],
    "a large body" => [ { body: nil, size: 25.megabytes + 512.kilobytes }, 413, "The body is 512 KB over the limit of 25 MiB." ],
    "a body that is not JSON" => [ { body: "hello" }, 400, "The body is not JSON in UTF-8." ],
    "a body that is not UTF-8" => [ { body: "\"\xFF\"" }, 400, "The body is not in UTF-8." ],
    "no signature" => [ { body: "{}" }, 401, "The x-hub-signature-256 header is missing." ],
    "a blank signature" => [ { body: "{}", headers: { "x-hub-signature-256" => "" } }, 401, "The x-hub-signature-256 header is missing." ],
    "a wrong signature" => [ { body: "{}", headers: { "x-hub-signature-256" => "sha256=00" } }, 401, "The signature did not match." ]
  }.each do |problem, (request, status, reason)|
    test "a request with #{problem} is refused and kept" do
      @source.update!(signature_check: "github")

      refusal = @source.receive(Webhook.new(**request))

      assert_equal [ status, reason ], [ refusal.status, refusal.reason ]
      assert_empty Event.all
      kept = @source.refused_requests.sole
      assert_equal [ status, reason, false ], [ kept.status, kept.reason, kept.passes ]
      assert request[:body] == kept.webhook.body
      assert_equal [ request.fetch(:request_method, "POST"), request[:size] || request[:body].bytesize, request.fetch(:headers, {}) ], [ kept.request_method, kept.size, kept.headers ]
    end
  end

  test "a source that waits for the secret of its sender refuses every request" do
    @source.update!(signature_check: "stripe")

    refusal = @source.receive(@source.sample(Source::Kind.find("stripe")))

    assert_equal [ 401, "postie had no secret to check stripe-signature with. Paste the endpoint's signing secret in the signature check of this source." ], [ refusal.status, refusal.words ]
    assert_equal "postie had no secret to check stripe-signature with.", @source.refused_requests.sole.reason
  end

  test "an old signature is refused, and a person can still let the request in" do
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_test")
    webhook = travel_to(6.minutes.ago) { @source.sample(Source::Kind.find("stripe")) }

    assert_equal [ 401, "The signature is more than 5 minutes old." ], @source.receive(webhook).then { [ it.status, it.reason ] }
    assert @source.refused_requests.sole.passes
  end

  test "a refused request keeps its URL, which the right secret can need" do
    @source.update!(signature_check: "trello")
    @source.paste_signing_secret("right")
    webhook = @source.sample(Source::Kind.find("trello"))
    @source.paste_signing_secret("wrong")
    @source.receive(webhook)
    refused = @source.refused_requests.sole
    assert_equal webhook.url, refused.url
    assert_no_match @source.token, refused.ciphertext_for(:url)
    assert_not refused.passes

    @source.paste_signing_secret("right")
    assert refused.reload.passes
  end

  test "a source keeps its last 200 refused requests, and those of no other source" do
    other = sources(:shop)
    other.receive(Webhook.new(body: "other"))

    stub_const(RefusedRequest, :KEPT, 2) { 3.times { |number| @source.receive(Webhook.new(body: "not JSON #{number}")) } }

    assert_equal [ "not JSON 1", "not JSON 2" ], @source.refused_requests.order(:id).map(&:body)
    assert_equal 1, other.refused_requests.count
    assert_equal 200, RefusedRequest::KEPT
  end

  test "the sender gets its answer when postie cannot keep the request, and the log does not have the request" do
    refusal = nil
    log = capture_log { refusal = @source.receive(Webhook.new(query_string: "\0", body: "a private note")) }

    assert_equal 400, refusal.status
    assert_empty RefusedRequest.all
    assert_match "A refused request of source #{@source.id} was not kept", log
    assert_no_match "private note", log
  end

  test "the right secret lets refused requests in, oldest first, each one once" do
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_right")
    webhooks = Array.new(2) { @source.sample(Source::Kind.find("stripe")) }
    @source.paste_signing_secret("whsec_wrong")
    [ webhooks.first, Webhook.new(body: "{}"), Webhook.new(body: "hello"), webhooks.second ].each { @source.receive(it) }
    assert_empty @source.refused_requests.passing
    refused = @source.refused_requests.order(:id).to_a

    @source.paste_signing_secret("whsec_right")
    assert_equal refused.values_at(0, 3), @source.refused_requests.passing.order(:id)

    travel 1.hour do
      assert_equal 2, @source.let_in_refused_requests
      assert_equal 0, @source.let_in_refused_requests
    end
    events = Event.order(:id)
    assert_equal webhooks.map(&:body), events.map(&:body)
    assert_equal refused.values_at(0, 3).map(&:created_at), events.map(&:refused_at)
    assert events.all?(&:let_in?)
    assert_equal [ "stripe" ], events.map(&:signature_check).uniq
    assert_equal refused.values_at(1, 2), @source.refused_requests.order(:id)
  end

  test "a request that came in goes through the connections of its source" do
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(body: "{}"))
    @source.update!(signature_check: nil)
    destination = Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a")
    connection = Connection.create!(source: @source, destination:, transform: sending("Hello"))

    assert_equal 1, @source.let_in_refused_requests
    assert_equal [ connection ], Event.sole.deliveries.map(&:connection)
  end

  test "a source without a check lets in what failed only the check" do
    @source.update!(signature_check: "github")
    [ "{}", "hello" ].each { |body| @source.receive(Webhook.new(body:)) }

    @source.update!(signature_check: nil)

    assert_equal [ "{}" ], @source.refused_requests.passing.map(&:body)
  end

  test "a refused request leaves after 7 days" do
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(body: "{}"))
    @source.update!(signature_check: nil)

    travel 7.days + 1.second do
      assert_equal 0, @source.let_in_refused_requests
      assert_empty Event.all
    end
  end

  test "every kind can send a sample that passes, and one that does not" do
    Source::Kind.signing.each do |checker|
      @source.update!(signature_check: checker.key)
      @source.paste_signing_secret("a secret") if checker.makes_secret?

      Source::Kind::ALL.each do |kind|
        assert_instance_of Event, @source.receive(@source.sample(kind)), "#{kind.key}, signed as #{checker.key}"
        assert_equal "The signature did not match.", @source.receive(@source.sample(kind, forged: true)).reason
      end
    end
  end

  test "the first webhook to arrive says what sends to the first source" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    first.receive(Webhook.new(body: "hello"))
    assert_nil first.reload.sender

    first.receive(Webhook.new(headers: { "x-shopify-topic" => "orders/create" }, body: "{}"))
    assert_equal [ "shopify", "Shopify" ], [ first.reload.kind, first.name ]

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    assert_equal "shopify", first.reload.kind
  end

  test "the first source has its name before its first event goes to a connection" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    Connection.create!(source: first, destination: Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello"))
    names = []

    ActiveSupport::Notifications.subscribed(->(*) { names << Source.find(first.id).name }, "enqueue.active_job") do
      first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    end

    assert_equal [ "GitHub" ], names
  end

  test "a webhook that postie fails to store does not say what sends to the first source" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)

    assert_raises(ArgumentError) { first.receive(Webhook.new(query_string: "\0", headers: { "x-github-event" => "push" }, body: "{}")) }

    assert_equal [ nil, Source::FIRST_NAME ], [ first.reload.kind, first.name ]
  end

  test "an event does not claim a check that a person turned on after the webhook passed" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    Source.find(first.id).update!(signature_check: "github")

    assert_nil first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}")).signature_check
  end

  test "the first webhook keeps a name that a person gave" do
    Source.delete_all
    first = Source.create!(name: "billing")

    first.receive(Webhook.new(body: '{"object":"event"}'))

    assert_equal [ "stripe", "billing" ], [ first.reload.kind, first.name ]
  end

  test "a request that a person lets in says what sends to the first source too" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME, signature_check: "github")
    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    first.update!(signature_check: nil)

    assert_equal 1, first.let_in_refused_requests
    assert_equal [ "github", "GitHub" ], [ first.reload.kind, first.name ]
  end

  test "a webhook does not change the kind that a person picked" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME, kind: "uptime")

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_equal [ "uptime", Source::FIRST_NAME ], [ first.reload.kind, first.name ]
  end
end
