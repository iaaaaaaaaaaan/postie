require "test_helper"
require "test_helpers/sns_test_helper"

class Source::IntakeTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, SnsTestHelper

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "an event keeps how the webhook arrived, what it is called, its topic and the id of its sender" do
    freeze_time
    webhook = Webhook.new(query_string: "a=1", headers: { "x-amz-sns-message-type" => "Notification", "x-amz-sns-message-id" => "72d3162e" }, body: '{"Subject":"Deploy finished"}')

    event = @source.receive(webhook)

    assert_equal Event.sole, event
    assert_equal [ "a=1", "Deploy finished", "Notification", "72d3162e", nil, nil ],
      event.values_at(:query_string, :name, :topic, :sender_id, :signature_check, :refused_at)
    assert_empty RefusedRequest.all
  end

  test "an event holds the JSON of a GitHub webhook that came as a form" do
    body = URI.encode_www_form(payload: '{"action":"opened"}')
    webhook = Webhook.new(headers: { "content-type" => "application/x-www-form-urlencoded", "x-github-event" => "issues" }, body:)

    event = @source.receive(webhook)

    assert_equal [ "issues · opened", "payload", '{"action":"opened"}', body ], event.values_at(:name, :read_as, :body, :raw_body)
  end

  {
    "JSON" => [ "{}", "application/json", Event ],
    "JSON as a text" => [ "{}", "text/plain", Event ],
    "nothing" => [ "", "application/json", Webhook::Refusal ]
  }.each do |name, (body, content_type, outcome)|
    test "10 MB of spaces before #{name} take no regular expression, which would take much memory" do
      timeout, Regexp.timeout = Regexp.timeout, 0.05

      webhook = Webhook.new(headers: { "content-type" => content_type }, body: " " * 10_000_000 + body)
      assert_instance_of outcome, @source.receive(webhook)
    ensure
      Regexp.timeout = timeout
    end
  end

  test "a webhook is not refused over the setup of its source" do
    @source.update_columns(kind: nil, name: "")

    event = @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_instance_of Event, event
    assert_equal "github", @source.reload.kind
  end

  test "the webhook lets go of the payload of its body before the event is stored, so a later field parses it again" do
    webhook = Webhook.new(headers: { "x-github-event" => "issues" }, body: '{"action":"opened"}')
    webhook.define_singleton_method(:forget_payload) { Event.none? ? super() : raise("The event is stored.") }

    assert_equal 1, parses_of(webhook.body) { @source.receive(webhook) }
    assert_equal 1, parses_of(webhook.body) { assert_equal "opened", webhook.fields["action"] }
  end

  {
    "another method" => [ { request_method: "PUT", body: "hello" }, 405, "Send the webhook with POST." ],
    "a large body" => [ { body: nil, size: 25.megabytes + 512.kilobytes }, 413, "The body is 512 KB over the limit of 25 MiB." ],
    "a body that is not JSON" => [ { body: "hello" }, 400, "The body is not JSON in UTF-8." ],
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

  # The payloads are those of the specification. The thin one has only the id of what it is about.
  test "a service that follows Standard Webhooks is a source like any other: its signature counts, and a webhook that it sends again is a repeat" do
    thin = { type: "contact.created", timestamp: "2022-11-03T20:26:10.344522Z", data: { id: "1f81eb52-5198-4599-803e-771906343485" } }
    full = thin.deep_merge(data: { type: "contact", fullName: "John Smith", phoneNumber: "(281) 332-2575" })
    service, source = StandardWebhooks.new_secret, sources(:shop)
    source.update!(signature_check: "generic")
    assert source.paste_signing_secret(service)
    send = ->(id, payload, secret: service, at: Time.current) { source.receive(Webhook.new(headers: StandardWebhooks.headers(id:, body: payload.to_json, secret:, at:), body: payload.to_json)) }

    first, second = send.("msg_1", thin), send.("msg_2", full)
    assert_equal [ [ "msg_1", "contact.created", nil ], [ "msg_2", "contact.created", nil ] ], [ first, second ].map { [ it.sender_id, it.topic, it.repeat_of_id ] }

    travel(5.seconds) { assert_equal first.id, send.("msg_1", thin).repeat_of_id }
    assert_equal "The signature did not match.", send.("msg_3", thin, secret: StandardWebhooks.new_secret).reason
    assert_equal "The webhook-timestamp is more than 5 minutes before the webhook came.", send.("msg_3", thin, at: 6.minutes.ago).reason
  end

  test "a sender that replaces its secret signs with both, and either is enough" do
    source, body = sources(:shop), "{}"
    source.update!(signature_check: "generic")
    signed = ->(secret) { StandardWebhooks.headers(id: "msg_1", body:, secret:) }
    signatures = [ StandardWebhooks.new_secret, source.signing_secret ].map { signed.(it)["webhook-signature"] }

    assert_instance_of Event, source.receive(Webhook.new(headers: signed.("whsec_").merge("webhook-signature" => signatures.join(" ")), body:))
  end

  test "a signed webhook that somebody else sends again is a repeat, whatever sender its other headers name" do
    source = sources(:shop).tap { it.update!(signature_check: "generic") }
    headers = StandardWebhooks.headers(id: "msg_1", body: "{}", secret: source.signing_secret)
    first, again = [ {}, { "x-github-event" => "push", "x-github-delivery" => "72d3162e" } ].map { source.receive(Webhook.new(headers: { **headers, **it }, body: "{}")) }

    assert_equal [ "msg_1", first.id ], [ again.sender_id, again.repeat_of_id ]
  end

  test "a webhook that nobody signs is a repeat too, by its webhook-id" do
    first, again = Array.new(2) { sources(:shop).receive(Webhook.new(headers: { "webhook-id" => "msg_1" }, body: "{}")) }

    assert_equal first.id, again.repeat_of_id
  end

  test "the timestamp of a refused webhook counts from when it came, however late the right secret is there" do
    source, secret = sources(:shop), StandardWebhooks.new_secret
    source.update!(signature_check: "generic")
    source.receive(Webhook.new(headers: StandardWebhooks.headers(id: "msg_1", body: "{}", secret:), body: "{}"))

    travel 1.day do
      source.paste_signing_secret(secret)
      assert_equal 1, source.let_in_refused_requests
    end
  end

  test "a message that Amazon SNS signed becomes an event, and says so" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    message = notification(MessageId: "da41e39f-ea4d-435a-b922-c6aae3915ebe")

    event = sns.receive(message)

    assert_equal [ "sns", "da41e39f-ea4d-435a-b922-c6aae3915ebe" ], event.values_at(:signature_check, :sender_id)
    assert_equal message.body, event.body
    assert_nil sns.receive(sns.sample(sns.sender)).signature_check, "Amazon SNS did not sign a sample"
  end

  test "a source of Amazon SNS refuses and keeps what Amazon SNS did not sign" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    forged = Webhook.new(headers: notification.headers, body: notification.body.sub("Hello", "Bye"))

    refusals = [ forged, Webhook.new(headers: { "x-github-event" => "push" }, body: "{}") ].map { |webhook| sns.receive(webhook) }

    assert_equal [ 401, 401 ], refusals.map(&:status)
    assert_empty Event.all
    assert_equal refusals.map(&:reason), sns.refused_requests.order(:id).map(&:reason)
  end

  test "the first signed message settles the AWS account that can send to a source" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    sns.receive(sns.sample(sns.sender))
    sns.receive(Webhook.new(headers: notification.headers, body: notification.body.sub("Hello", "Bye")))
    assert_nil sns.reload.aws_account

    sns.receive(notification)
    assert_equal "123456789012", sns.reload.aws_account

    another_topic = notification(TopicArn: "arn:aws:sns:us-west-2:123456789012:billing", MessageId: "2")
    another_account = notification(TopicArn: "arn:aws:sns:us-west-2:210987654321:deploys", MessageId: "3")
    assert_instance_of Event, sns.receive(another_topic)
    refusal = sns.receive(another_account)
    assert_equal 403, refusal.status
    assert_match "210987654321", refusal.reason
    assert_no_match "123456789012", refusal.reason, "The other account reads the answer."
    assert_equal [ 403, false ], sns.refused_requests.last.values_at(:status, :passes)
  end

  test "of two AWS accounts that send at the same moment, only the first one gets in" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    waiting = [ "210987654321" ]
    another_is_first = lambda do |payload|
      another = waiting.shift if payload[:sql].include?('SET "aws_account"')
      sns.update_columns(aws_account: another) if another
    end

    as_starts("sql.active_record", another_is_first) do
      assert_equal 403, Source.find(sns.id).receive(notification).status
    end

    assert_equal "210987654321", sns.reload.aws_account
  end

  test "postie confirms no subscription of a second AWS account" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    sns.receive(confirmation)
    sns.reload

    assert_no_enqueued_jobs only: ConfirmSubscriptionJob do
      assert_equal 403, sns.receive(confirmation(TopicArn: "arn:aws:sns:us-west-2:210987654321:deploys")).status
    end
    assert_equal [ "123456789012", 1 ], [ sns.aws_account, sns.url_checks.count ]
  end

  test "a new URL starts again with any AWS account, and the old one keeps its own" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    sns.receive(notification)
    sns.reload.replace_token(keep: 1.day)
    old_url_id = sns.retired_credentials.sole.id
    another = "arn:aws:sns:us-west-2:210987654321:deploys"
    assert_equal [ "replaced the URL of", [ "token" ] ], [ Change.last.did, Change.last.columns.keys ]

    [ notification(MessageId: "2", TopicArn: another), confirmation(TopicArn: another) ].each do |kept_out|
      assert_equal 403, receive_by_old_url(sns, kept_out, old_url_id).status
    end
    assert_instance_of Event, receive_by_old_url(sns, notification(MessageId: "3"), old_url_id)
    assert_nil sns.reload.aws_account

    sns.receive(notification(MessageId: "4", TopicArn: another))
    assert_equal "210987654321", sns.reload.aws_account
    assert_equal 403, sns.receive(notification(MessageId: "5")).status
    assert_instance_of Event, receive_by_old_url(sns, notification(MessageId: "6"), old_url_id)
    assert_empty sns.url_checks
  end

  test "the first message settles an old URL too, when none had come before it was replaced" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    sns.replace_token(keep: 1.day)
    old_url = sns.retired_credentials.sole

    receive_by_old_url(sns, notification, old_url.id)

    assert_equal [ "123456789012", nil ], [ old_url.reload.aws_account, sns.reload.aws_account ]
  end

  test "a message that came by an old URL cannot be let in once that URL has ended" do
    sns = Source.create!(name: "Alarms", kind: "sns", aws_account: "123456789012")
    sns.replace_token(keep: 1.day)
    old_url = sns.retired_credentials.sole
    another = notification(TopicArn: "arn:aws:sns:us-west-2:210987654321:deploys")
    aws.pages.clear
    assert_equal 503, receive_by_old_url(sns, another, old_url.id).status
    start_aws
    old_url.destroy!

    assert_equal 0, sns.let_in_refused_requests

    assert_equal [ 403 ], sns.refused_requests.map(&:status)
    assert_nil sns.reload.aws_account
  end

  test "postie confirms no subscription by an old URL that ends while it waits for the certificate" do
    sns = Source.create!(name: "Alarms", kind: "sns", aws_account: "123456789012")
    sns.replace_token(keep: 1.day)
    old_url = sns.retired_credentials.sole
    start_aws { old_url.destroy! }

    assert_no_enqueued_jobs only: ConfirmSubscriptionJob do
      another = confirmation(TopicArn: "arn:aws:sns:us-west-2:210987654321:deploys")
      assert_equal 403, receive_by_old_url(sns, another, old_url.id).status
    end
    assert_empty sns.url_checks
  end

  test "a message that a person lets in settles the AWS account as well" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    aws.pages.clear
    sns.receive(notification)
    sns.receive(notification(MessageId: "2", TopicArn: "arn:aws:sns:us-west-2:210987654321:deploys"))
    start_aws

    assert_equal 1, sns.let_in_refused_requests

    assert_equal "123456789012", sns.reload.aws_account
    assert_equal [ 403 ], sns.refused_requests.map(&:status)
  end

  test "a forged message of Amazon SNS does not say what sends to the first source" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)

    first.receive(Webhook.new(headers: notification.headers, body: notification.body.sub("Hello", "Bye")))

    assert_nil first.reload.kind
  end

  test "a message that Amazon SNS signed is a repeat, whatever somebody else makes of its headers" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    first = sns.receive(notification)

    [ { "x-amz-sns-message-id" => "1" }, { "x-github-event" => "push", "x-github-delivery" => "1" } ].each do |headers|
      assert_equal first.id, sns.receive(notification.with_headers(headers)).repeat_of_id
    end
  end

  test "a message of Amazon SNS does not get past the check of another signature" do
    @source.update!(signature_check: "github")
    unsettled = Source.create!(name: "Webhooks", signature_check: "github").tap { |source| source.update_columns(kind: nil) }

    [ @source, unsettled ].each do |source|
      assert_equal "The x-hub-signature-256 header is missing.", source.receive(notification).reason
    end
  end

  test "what postie could not check for lack of a certificate can come in, when it passes then" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    aws.pages.clear
    late = notification
    forged = Webhook.new(headers: late.headers, body: late.body.sub("Hello", "Bye"))
    [ late, forged, confirmation ].each { |webhook| assert_equal 503, sns.receive(webhook).status }

    assert_equal 0, sns.let_in_refused_requests
    assert_equal 2, sns.refused_requests.passing.count

    start_aws
    assert_equal 1, sns.let_in_refused_requests
    assert_equal late.body, Event.last.body
    assert_equal [ 401, 503 ], sns.refused_requests.order(:id).map(&:status)
    assert_empty sns.refused_requests.passing
  end

  test "letting in ends after a while when AWS does not answer" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    aws.pages.clear
    3.times { |number| sns.receive(notification(MessageId: number.to_s)) }
    asked_of_aws
    start_aws { travel 15.seconds }
    aws.pages.clear

    assert_equal 0, sns.let_in_refused_requests

    assert_equal 2, asked_of_aws.size
  end

  test "what Amazon SNS did not sign can come in while its source is another one" do
    sns = Source.create!(name: "Alarms", kind: "sns")
    sns.receive(Webhook.new(headers: notification.headers, body: notification.body.sub("Hello", "Bye")))

    sns.change_setup(kind: "generic")
    assert_equal 1, sns.refused_requests.passing.count
    asked_of_aws
    Rails.cache.clear

    sns.change_setup(kind: "sns")
    assert_equal 0, sns.refused_requests.passing.count
    assert_empty asked_of_aws, "Other webhooks would wait for the answer."
  end

  test "a source keeps its last 200 refused requests, and those of no other source" do
    other = sources(:shop)
    other.receive(Webhook.new(body: "other"))

    stub_const(RefusedRequest, :KEPT, 2) { 3.times { |number| @source.receive(Webhook.new(body: "not JSON #{number}")) } }

    assert_equal [ "not JSON 1", "not JSON 2" ], @source.refused_requests.order(:id).map(&:body)
    assert_equal 1, other.refused_requests.count
  end

  test "the sender gets its answer when postie cannot keep the request, and the log does not have the request" do
    refusal = nil
    log = capture_log { refusal = @source.receive(Webhook.new(request_method: nil, body: "a private note")) }

    assert_equal 405, refusal.status
    assert_empty RefusedRequest.all
    assert_match "A refused request of source #{@source.id} was not kept", log
    assert_no_match "private note", log
  end

  test "the right secret lets refused requests in, oldest first, each one once" do
    @source.update!(signature_check: "github")
    @source.paste_signing_secret("right")
    webhooks = Array.new(2) { @source.sample(Source::Kind.find("github")) }
    @source.paste_signing_secret("wrong")
    [ webhooks.first, Webhook.new(body: "{}"), Webhook.new(body: "hello"), webhooks.second ].each { @source.receive(it) }
    assert_empty @source.refused_requests.passing
    refused = @source.refused_requests.order(:id).to_a

    @source.paste_signing_secret("right")
    assert_equal refused.values_at(0, 3), @source.refused_requests.passing.order(:id)

    travel 1.hour do
      assert_equal 2, @source.let_in_refused_requests
      assert_equal 0, @source.let_in_refused_requests
    end
    events = Event.order(:id)
    assert_equal webhooks.map(&:body), events.map(&:body)
    assert_equal refused.values_at(0, 3).map(&:created_at), events.map(&:refused_at)
    assert events.all?(&:let_in?)
    assert_equal [ "github" ], events.map(&:signature_check).uniq
    assert_equal refused.values_at(1, 2), @source.refused_requests.order(:id)
  end

  test "a large refused request fails until a job has checked it with the new secret" do
    @source.update!(signature_check: "github")
    @source.paste_signing_secret("wrong")
    @source.receive signed("{}", "right")
    @source.receive signed(large_body, "right")

    @source.paste_signing_secret("right")
    assert_equal [ "{}" ], @source.refused_requests.passing.map(&:body)
    assert_equal 1, @source.let_in_refused_requests

    perform_enqueued_jobs only: RecheckRefusedRequestsJob
    assert_equal [ large_body ], @source.refused_requests.passing.map(&:body)
  end

  test "a large refused request that passed fails again with the next secret" do
    @source.update!(signature_check: "github")
    @source.receive signed(large_body, "right")
    @source.refused_requests.update_all(passes: true)

    @source.paste_signing_secret("next")

    assert_empty @source.refused_requests.passing
  end

  test "a job checks a large refused request with the secret that a person saved meanwhile" do
    @source.update!(signature_check: "github")
    @source.paste_signing_secret("wrong")
    @source.receive signed(large_body, "right")
    save_secret = -> { Source.find(@source.id).paste_signing_secret("right") }

    before_query(2, save_secret) { RecheckRefusedRequestsJob.perform_now(@source.id) }

    assert_equal 1, @source.refused_requests.passing.count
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
    [ "{}", "hello", large_body ].each { |body| @source.receive(Webhook.new(body:)) }

    @source.update!(signature_check: nil)

    assert_equal [ "{}", large_body ], @source.refused_requests.passing.order(:id).map(&:body)
  end

  test "every kind can send a sample that passes" do
    Source::Kind.signing.each do |checker|
      @source.update!(signature_check: checker.key)

      Source::Kind::ALL.each do |kind|
        assert_instance_of Event, @source.receive(@source.sample(kind)), "#{kind.key}, signed as #{checker.key}"
      end
    end
  end

  test "the first webhook to arrive says what sends to the first source" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    first.receive(Webhook.new(body: "hello"))
    assert_nil first.reload.sender

    first.receive(notification)
    assert_equal [ "sns", "Amazon SNS" ], [ first.reload.kind, first.name ]

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    assert_equal "sns", first.reload.kind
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

    Event.lease_connection.add_check_constraint :events, "false", name: "refused"

    assert_raises ActiveRecord::CheckViolation do
      first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    end

    assert_equal [ nil, Source::FIRST_NAME ], [ first.reload.kind, first.name ]
  end

  test "an event does not claim a check that a person turned on after the webhook passed" do
    Source.delete_all
    first = Source.create!(name: Source::FIRST_NAME)
    Source.find(first.id).update!(signature_check: "github")

    assert_nil first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}")).signature_check
  end

  test "a GitHub source has a secret from the start, and refuses an unsigned webhook from the first signed one on" do
    source = Source.create!(name: "GitHub", kind: "github")
    secret = source.signing_secret
    { "none" => nil, "another secret" => "x" }.each { |what, with| assert_equal [ Event, nil ], receive_ping(source, with), what }
    source.receive(source.sample(source.sender))
    source.paste("{}", by: users(:one))
    assert_nil source.reload.signature_check, "postie made these for a person, so they say nothing about GitHub"

    assert_equal [ Event, "github" ], receive_ping(source, secret)
    assert_equal [ Source::Kind.find("github"), secret ], source.reload.then { [ it.checker, it.signing_secret ] }
    assert_equal [ Webhook::Refusal, Webhook::Refusal, Event ], [ nil, "x", secret ].map { receive_ping(source, it).first }
  end

  test "a person who turns the check on or off is right, whatever came before" do
    source = Source.create!(name: "GitHub", kind: "github")
    secret = source.signing_secret

    source.change_check("github")
    assert_equal secret, source.signing_secret, "GitHub can have it already"

    [ source, Source.create!(name: "Shop", kind: "github") ].each do |one|
      secret = one.signing_secret
      one.change_check("")
      assert_equal [ Event, nil ], receive_ping(one, secret)
      assert_equal [ nil, nil, nil ], one.reload.values_at(:signature_check, :signing_secret, :signing_secret_made_at)
    end
  end

  test "the start of the check has no undo, which would let everybody in and drop the secret" do
    source = Source.create!(name: "GitHub", kind: "github")
    receive_ping(source, source.signing_secret)

    assert_equal "postie turned on signature checks for GitHub", Change.last.sentence
    assert_not_predicate Change.last, :undoable?
  end

  test "what the check refused passes only while it is off" do
    source = Source.create!(name: "Shop", kind: "generic", signature_check: "generic")
    receive_ping(source, nil)

    source.change_setup(kind: "github")
    assert_equal 1, source.refused_requests.passing.count
    receive_ping(source, source.signing_secret)
    assert_equal 0, source.refused_requests.passing.count
  end

  test "the secret goes with the sender, and a source from before has none until a person turns the check on" do
    source = Source.create!(name: "GitHub", kind: "github")
    secret = source.signing_secret

    source.change_sender("sns")
    assert_nil source.signing_secret
    source.change_sender("github")
    assert_not_includes [ nil, secret ], source.signing_secret

    receive_ping(source, source.signing_secret)
    source.change_setup(kind: "sns")
    assert_equal [ nil, nil ], source.reload.values_at(:signature_check, :signing_secret), "Amazon SNS does not sign as GitHub does"
    assert_equal [ Event, nil ], receive_ping(@source, "a secret of GitHub's own")
    assert_nil @source.reload.signing_secret
  end

  test "the first webhook keeps a name that a person gave" do
    Source.delete_all
    first = Source.create!(name: "billing")

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_equal [ "github", "billing" ], [ first.reload.kind, first.name ]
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
    first = Source.create!(name: Source::FIRST_NAME, kind: "generic")

    first.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_equal [ "generic", Source::FIRST_NAME ], [ first.reload.kind, first.name ]
  end

  private
    def receive_by_old_url(source, webhook, old_url_id)
      source.receive Webhook.new(headers: webhook.headers, body: webhook.body, old_url_id:)
    end

    def signed(body, secret)
      Source::GithubSignature.sign(Webhook.new(body:), secret)
    end

    def large_body
      { note: "x" * 128.kilobytes }.to_json
    end

    def signed_ping(secret)
      ping = Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}")
      secret ? Source::GithubSignature.sign(ping, secret) : ping
    end

    # What postie makes of it, read anew as for each request, and which check the event has passed.
    def receive_ping(source, secret)
      Source.find(source.id).receive(signed_ping(secret)).then { [ it.class, (it.signature_check if it.is_a?(Event)) ] }
    end
end
