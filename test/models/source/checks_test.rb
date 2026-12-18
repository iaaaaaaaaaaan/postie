require "test_helper"

class Source::ChecksTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  TOPIC = "arn:aws:sns:us-west-2:123456789012:deploys"

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "Trello's HEAD gets a 200" do
    become "trello"

    assert_answer 200, "", @source.receive(Webhook.new(request_method: "HEAD"))
    assert_equal [ "trello", "HEAD", 200, true ], @source.url_checks.sole.values_at(:kind, :request_method, :status, :passed)
    assert_empty Event.all
    assert_empty RefusedRequest.all
  end

  test "Dropbox gets its challenge back" do
    become "dropbox"

    assert_answer 200, "a <b>&é", @source.receive(get("challenge" => "a <b>&é"))
    assert_equal 405, @source.receive(get("challenge[]" => [ "a" ], "other" => "b")).status
    assert_equal 405, @source.receive(Webhook.new(request_method: "GET", query_string: "challenge=%zz")).status
  end

  test "Meta gets its challenge back only with the verify token" do
    become "meta"
    asked = { "hub.mode" => "subscribe", "hub.challenge" => "1158201444" }

    assert_answer 200, "1158201444", @source.receive(get(**asked, "hub.verify_token" => @source.verify_token))
    [ {}, { "hub.verify_token" => "another" }, { "hub.verify_token" => @source.token } ].each do |token|
      assert_answer 403, "", @source.receive(get(**asked, **token))
    end
    assert_equal [ true, false, false, false ], @source.url_checks.order(:id).map(&:passed)
  end

  test "a verify token is of one URL of one source" do
    token = @source.verify_token
    assert_match(/\A\h{32}\z/, token)
    assert_equal token, Source.find(@source.id).verify_token
    assert_not_equal token, sources(:shop).verify_token

    @source.replace_token
    assert_not_equal token, @source.verify_token
  end

  test "Asana gets its secret back, and postie checks each webhook with it" do
    become "asana"
    answer = @source.receive(hook_secret("b537207f"))

    assert_answer 200, "", answer
    assert_equal "b537207f", answer.headers["x-hook-secret"]
    assert_equal [ "asana", "b537207f", false ], @source.reload.values_at(:signature_check, :signing_secret, :signing_secret_made)

    body = '{"events":[{"action":"changed","resource":{"resource_type":"task"}}]}'
    signature = OpenSSL::HMAC.hexdigest("SHA256", "b537207f", body)
    assert_equal "task · changed", @source.receive(Webhook.new(headers: { "x-hook-signature" => signature }, body:)).name
    assert_equal 401, @source.receive(Webhook.new(headers: { "x-hook-signature" => signature }, body: "#{body} ")).status
  end

  test "nobody who has the URL can replace the secret of Asana, or a check that a person turned on" do
    become "asana"
    @source.receive(hook_secret("first"))

    answer = @source.receive(hook_secret("second"))
    assert_answer 403, "", answer
    assert_nil answer.headers["x-hook-secret"]
    assert_equal "first", @source.reload.signing_secret

    @source.update!(signature_check: "generic")
    made = @source.signing_secret
    assert_equal 403, @source.receive(hook_secret("second")).status
    assert_equal [ "generic", made ], @source.reload.values_at(:signature_check, :signing_secret)

    @source.update!(signature_check: nil)
    assert_equal 200, @source.receive(hook_secret("second")).status
    assert_equal "second", @source.reload.signing_secret
  end

  test "a source that waits for Asana's secret takes the first one, and then lets in what it refused" do
    become "asana"
    @source.update!(signature_check: "asana")
    body = '{"events":[{"action":"added","resource":{}}]}'
    refusal = @source.receive(Webhook.new(headers: { "x-hook-signature" => OpenSSL::HMAC.hexdigest("SHA256", "first", body) }, body:))
    assert_equal "postie has no secret to check x-hook-signature with yet. Make the webhook in Asana again, and postie takes its secret.", refusal.reason

    @source.receive(hook_secret("first"))

    assert_equal 1, @source.reload.let_in_refused_requests
  end

  test "a heartbeat of Asana is no event" do
    become "asana"
    @source.receive(hook_secret("first"))

    assert_answer 200, "", @source.receive(Webhook.new(body: '{"events": []}'))
    assert_empty Event.all
    assert_equal 2, @source.url_checks.count

    @source.update!(kind: "github", signature_check: nil)
    assert_instance_of Event, @source.receive(Webhook.new(body: '{"events": []}'))
  end

  test "postie confirms a subscription of Amazon SNS in a job, at the address that it makes itself" do
    become "sns"
    message = confirmation("SubscribeURL" => "https://example.com/")

    assert_enqueued_with(job: ConfirmSubscriptionJob) { assert_answer 200, "", @source.receive(message) }
    check = @source.url_checks.sole
    assert_equal "https://sns.us-west-2.amazonaws.com/?Action=ConfirmSubscription&Token=2336412f&TopicArn=arn%3Aaws%3Asns%3Aus-west-2%3A123456789012%3Adeploys", check.confirm_url
    assert_not_includes check.ciphertext_for(:confirm_url), "2336412f"
    assert_empty Event.all
  end

  test "postie visits no address for a confirmation without a topic of Amazon SNS" do
    become "sns"

    assert_no_enqueued_jobs do
      [ confirmation("TopicArn" => "arn:aws:sns:example.com/:123456789012:deploys"), confirmation("Token" => nil), Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: "hello") ].each do |message|
        assert_answer 400, "", @source.receive(message)
      end
    end
  end

  test "a message that someone unsubscribed is no event, and its token goes nowhere" do
    become "sns"

    assert_no_enqueued_jobs do
      assert_answer 200, "", @source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "UnsubscribeConfirmation" }, body: { "TopicArn" => TOPIC, "Token" => "2336412f" }.to_json))
    end
    assert_empty Event.all
    assert_equal [ "It says that the subscription to deploys ended, so nothing more comes from it.", nil ], @source.url_checks.sole.values_at(:note, :confirm_url)
  end

  test "a source answers no check of another kind, and says whose it was" do
    {
      Webhook.new(request_method: "HEAD") => "Trello", get("challenge" => "a") => "Dropbox", get("hub.mode" => "subscribe") => "Meta",
      hook_secret("a secret") => "Asana", Webhook.new(headers: { "x-hook-secret" => "a secret" }, body: "{}") => "Asana",
      confirmation => "Amazon SNS"
    }.each do |webhook, title|
      refusal = @source.receive(webhook)

      assert_equal "This looks like #{title}'s check of the URL, which only #{title.start_with?("A") ? "an" : "a"} #{title} source answers.", refusal.reason
      assert_equal title, Source::Kind.find(@source.refused_requests.newest_first.first.check_of).title
    end
    assert_empty @source.refused_requests.passing
    assert_empty @source.url_checks + Event.all
    assert_not_includes @source.refused_requests.map(&:headers).to_s, "a secret"
  end

  test "a first source answers the check of any sender, and its first event still says what sends to it" do
    Source.delete_all
    @source = Source.create!(name: Source::FIRST_NAME)

    assert_equal 200, @source.receive(Webhook.new(request_method: "HEAD")).status
    assert_equal 200, @source.receive(confirmation).status
    assert_equal 405, @source.receive(get("hub.mode" => "subscribe")).status
    assert_equal 200, @source.receive(hook_secret("first")).status
    assert_equal [ nil, "asana" ], @source.reload.values_at(:kind, :signature_check)
    assert_equal 200, @source.receive(Webhook.new(body: '{"events": []}')).status
    assert_equal %w[ trello sns asana asana ], @source.url_checks.order(:id).map(&:kind)
  end

  test "a source keeps its last 20 checks" do
    become "trello"

    stub_const(UrlCheck, :KEPT, 2) { 3.times { @source.receive(Webhook.new(request_method: "HEAD")) } }

    assert_equal 2, @source.url_checks.count
    assert_equal 20, UrlCheck::KEPT
  end

  test "each kind whose check leaves nothing behind can send it from the page" do
    with_sample = Source::Kind::ALL.select { |kind| kind.handshake&.sample? }
    assert_equal %w[ trello dropbox meta ], with_sample.map(&:key)

    with_sample.each do |kind|
      become kind.key
      assert_equal 200, @source.check_url.status, kind.key
      assert_match(/\ASent from this page\. /, @source.url_checks.newest_first.first.note)
    end
  end

  private
    def become(kind)
      @source.update!(kind:)
    end

    def get(query)
      Webhook.new(request_method: "GET", query_string: Rack::Utils.build_query(query))
    end

    def hook_secret(secret)
      Webhook.new(headers: { "x-hook-secret" => secret }, body: "")
    end

    def confirmation(changed = {})
      body = { "Type" => "SubscriptionConfirmation", "TopicArn" => TOPIC, "Token" => "2336412f", "SubscribeURL" => "https://sns.us-west-2.amazonaws.com/?Action=ConfirmSubscription" }.merge(changed)
      Webhook.new(headers: { "content-type" => "text/plain; charset=UTF-8", "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: body.to_json)
    end

    def assert_answer(status, body, answer)
      assert_instance_of Source::Handshake::Answer, answer
      assert_equal [ status, body ], [ answer.status, answer.body ]
    end
end
