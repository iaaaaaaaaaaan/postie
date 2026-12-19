require "test_helper"
require "test_helpers/aws_test_helper"

class Destination::S3Test < ActiveSupport::TestCase
  include AwsTestHelper

  # A store that keeps the first object at a key, as If-None-Match asks for.
  setup do
    @objects = {}
    @readable = true
    @store = start_endpoint do |request|
      sleep @wait if @wait
      there = @objects[request.path]
      if request.method == "HEAD" then !@readable ? [ 403, {}, [] ] : there ? [ 200, { **there.headers.slice("x-amz-meta-postie-event", "x-amz-meta-postie-delivery"), "content-length" => there.body.bytesize.to_s }, [] ] : [ 404, {}, [] ]
      elsif there then [ 412, {}, [ "<Error><Code>PreconditionFailed</Code></Error>" ] ]
      else @objects[request.path] = request and [ @answer || 200, {}, [] ]
      end
    end
  end

  {
    "https://acme-events.s3.eu-central-1.amazonaws.com" => [ "https://acme-events.s3.eu-central-1.amazonaws.com/a.json", "eu-central-1" ],
    "https://s3.eu-central-1.amazonaws.com/acme-events/" => [ "https://s3.eu-central-1.amazonaws.com/acme-events/a.json", "eu-central-1" ],
    "https://acme-us-west-2.s3.amazonaws.com/hooks" => [ "https://acme-us-west-2.s3.amazonaws.com/hooks/a.json", "us-east-1" ],
    "https://s3-ap-northeast-2.amazonaws.com/a" => [ "https://s3-ap-northeast-2.amazonaws.com/a/a.json", "ap-northeast-2" ],
    "https://a.s3.dualstack.us-gov-west-1.amazonaws.com" => [ "https://a.s3.dualstack.us-gov-west-1.amazonaws.com/a.json", "us-gov-west-1" ],
    "https://events.s3.cn-north-1.amazonaws.com.cn" => [ "https://events.s3.cn-north-1.amazonaws.com.cn/a.json", "cn-north-1" ],
    "http://storage.internal:9000/events" => [ "http://storage.internal:9000/events/a.json", "us-east-1" ]
  }.each do |url, (object, region)|
    test "an object for #{url} goes to #{region}" do
      destination = build(bucket_url: url)
      assert destination.valid?, destination.errors.full_messages.to_sentence

      preview = destination.preview(a_message({ "body" => "a", "key" => "a.json" }))
      assert_equal [ "PUT #{object}", "/#{region}/s3/aws4_request" ], [ preview[:request_line], preview[:request_headers]["authorization"][%r{/[^/]+/s3/aws4_request}] ]
    end
  end

  test "a store of one's own can name its region" do
    assert_match "/garage/s3/", build(bucket_url: "https://storage.example.com/events", region: "garage").preview(a_message({ "body" => "a" }))[:request_headers]["authorization"]
  end

  {
    "Bucket URL must be an https:// or http:// URL with a host" => [ "", "storage.example.com/events", "ftp://storage.example.com/a", "https:///events" ].map { { bucket_url: it } },
    "Bucket URL is not a URL that a request can use. Encode a character like | as %7C, and write a host like bücher.example with its xn-- name" => [ "https://storage.example.com/a b", "https://storage.example.com/%zz", "https://storage.example.com/a|b" ].map { { bucket_url: it } },
    "Bucket URL must have the name of the bucket in it" => [ "https://s3.us-east-1.amazonaws.com", "https://s3.amazonaws.com/" ].map { { bucket_url: it } },
    "Bucket URL must not have a part after ?" => [ { bucket_url: "https://storage.example.com/events?X-Amz-Signature=a" } ],
    "Bucket URL must not have a user and a password. Pick how postie signs in instead" => [ { bucket_url: "https://a:b@storage.example.com/events" } ],
    "Region must be a name such as eu-central-1" => [ { region: "eu central" }, { region: "a/b" } ],
    "Access key ID must be letters, digits, dots and dashes" => [ { access_key_id: "" }, { access_key_id: "a/b" }, { access_key_id: "abc\nd: 1" } ]
  }.each do |error, setups|
    test "a setup is refused: #{error}" do
      setups.each do |setup|
        destination = build(**setup)

        assert destination.invalid?, setup.inspect
        assert_equal error, destination.errors.full_messages.first
      end
    end
  end

  test "an event is stored under its source, its day and its ID, signed, and only where nothing is yet" do
    event = sources(:github).events.create!(headers: {}, body: "{}", created_at: Time.utc(2026, 12, 19, 23, 59))

    outcome = bucket.deliver(a_message({ "body" => { "id" => 7 } }, event:))

    request = @store.requests.pop(true)
    assert_instance_of Destination::Delivered, outcome
    assert signed_with?(SECRET, request)
    assert_equal [ "PUT", "/acme-events/source-#{event.source_id}/2026-12-19/#{event.id}-postie-7.json", '{"id":7}' ], [ request.method, request.path, request.body ]
    assert_equal [ "application/json", "*", Digest::MD5.base64digest('{"id":7}'), event.id.to_s, "postie-7" ], request.headers.values_at("content-type", "if-none-match", "content-md5", "x-amz-meta-postie-event", "x-amz-meta-postie-delivery")
  end

  test "a key of the flow keeps its slashes and all its characters, and is signed as it goes" do
    bucket.deliver a_message({ "body" => "Paid é", "key" => " /orders/2026 + a=b&c/é (1)*'!~$@:;,.txt " })

    request = @store.requests.pop(true)
    assert signed_with?(SECRET, request)
    assert_equal "/acme-events/orders/2026 + a=b&c/é (1)*'!~$@:;,.txt", URI.decode_uri_component(request.path)
    assert_equal [ "Paid é", "text/plain; charset=utf-8" ], [ request.body.dup.force_encoding("UTF-8"), request.headers["content-type"] ]
  end

  # The answer to the first try is lost, so postie does not know that the object is there.
  [ {}, { "key" => "orders/7.json" } ].each do |key|
    test "a retry stores no second object #{"under a key of the flow" if key.any?}, days later too" do
      event = sources(:github).events.create!(headers: {}, body: "{}", created_at: 2.days.ago)
      @answer = 500
      assert_instance_of Destination::Retry, bucket.deliver(a_message({ "body" => "a", **key }, event:))

      travel 1.day
      again = bucket.deliver(a_message({ "body" => "a", **key }, event:))

      assert_instance_of Destination::Delivered, again
      assert_equal [ 412, "An earlier try had stored it already." ], [ again.exchange.response_code, again.exchange.error ]
      assert_equal 1, @objects.size
    end
  end

  test "the look at an object that is there already has only the time that is left" do
    bucket.deliver a_message({ "body" => "a", "key" => "a.json" })
    @wait = 0.6

    again = Deadline.within(1) { bucket.deliver(a_message({ "body" => "a", "key" => "a.json" })) }

    assert_instance_of Destination::Retry, again
    assert_equal "The bucket did not answer in time.", again.exchange.error
  end

  test "Send test has one deadline for everything that it asks of the bucket" do
    event = sources(:github).events.create!(headers: {}, body: { id: 7 }.to_json)
    try_out bucket, event
    @wait = 0.4

    # It writes and then looks twice, and the second look has too little time left to find the event.
    assert_equal "error", stub_const(TestDelivery, :TIME_LIMIT, 1) { try_out(bucket, event) }.status
  end

  test "a retry after the source got another name stores no second object" do
    event = sources(:github).events.create!(headers: {}, body: "{}")
    @answer = 500
    bucket.deliver a_message({ "body" => "a" }, event:)
    event.source.update!(name: "Billing")

    assert_equal "An earlier try had stored it already.", bucket.deliver(a_message({ "body" => "a" }, event:)).exchange.error
    assert_equal 1, @objects.size
  end

  test "two deliveries of one event are two objects, and another object at a key is never written over" do
    first, second = %w[ postie-1 postie-2 ].map { bucket.deliver(a_message({ "body" => "a" }, id: it)) }
    assert_equal [ Destination::Delivered ] * 2, [ first.class, second.class ]

    bucket.deliver a_message({ "body" => "a", "key" => "latest.json" }, id: "postie-1")
    other = bucket.deliver(a_message({ "body" => "b", "key" => "latest.json" }, id: "postie-2"))

    assert_instance_of Destination::Rejected, other
    assert_equal "The bucket answered 412 Precondition Failed. An object is at this key already, and postie writes over nothing. Give each event a key of its own.", bucket.explain(412, other.exchange.response_body)
    assert_equal "a", @objects["/acme-events/latest.json"].body
  end

  test "when the access key cannot read, an object at a key of the flow may be another one, and postie does not guess" do
    @readable = false
    bucket.deliver a_message({ "body" => "a", "key" => "a.json" })

    assert_instance_of Destination::Rejected, bucket.deliver(a_message({ "body" => "a", "key" => "a.json" }))
  end

  test "Send test of an event that the bucket has at the key of the flow already writes nothing, and is no failure" do
    destination = bucket.tap(&:save!)
    event = sources(:github).events.create!(headers: {}, body: '{"id":7}')
    destination.deliver a_message({ "body" => "a", "key" => "orders/7.json" }, event:)

    result = try_out(destination, event)
    assert_equal [ "skip", "Nothing stored", "The bucket let postie in. It has this event at the same key already, and postie writes over nothing." ], [ result.status, result.title, result.text ]
    assert_equal "a", @objects["/acme-events/orders/7.json"].body
  end

  test "Send test stores an object, and fails at the key of another event or where postie cannot read what is there" do
    destination = bucket.tap(&:save!)
    event, other = Array.new(2) { sources(:github).events.create!(headers: {}, body: '{"id":7}') }

    assert_equal [ "Test stored", "The bucket answered 200 OK. It stored the object." ], try_out(destination, event).then { [ it.title, it.text ] }
    assert_equal "Nothing stored", try_out(destination, event).title
    assert_equal [ "error", "The bucket answered 412 Precondition Failed. An object is at this key already, and postie writes over nothing. Give each event a key of its own." ], try_out(destination, other).then { [ it.status, it.text ] }
    @readable = false
    assert_equal "error", try_out(destination, event).status
  end

  test "a preview shows an ID that is still to come as it is, and any other character as the URL has it" do
    event = sources(:github).events.create!(headers: {}, body: "{}", created_at: Time.utc(2026, 12, 19))
    line = ->(payload) { build.preview(a_message({ "body" => "a", **payload }, id: "postie-…", event:))[:request_line] }

    assert_equal "PUT https://acme-events.s3.us-east-1.amazonaws.com/source-#{event.source_id}/2026-12-19/#{event.id}-postie-….json", line.({})
    assert_equal "PUT https://acme-events.s3.us-east-1.amazonaws.com/orders/%C3%A9%E2%80%A6.json", line.({ "key" => "orders/é….json" })
  end

  {
    "a missing name" => [ "orders/", "The key ends with /, so the name of the object is missing." ],
    "a way up" => [ "orders/../a", "A key has no . or .. between its slashes, and no control characters." ],
    "a line break" => [ "a\nb", "A key has no . or .. between its slashes, and no control characters." ],
    "a long key" => [ "é" * 513, "A key is at most 1,024 bytes." ]
  }.each do |problem, (key, error)|
    test "#{problem} sends nothing" do
      assert_equal error, assert_raises(Destination::Unsendable) { bucket.deliver(a_message({ "body" => "a", "key" => key })) }.message
      assert_empty @store.requests
    end
  end

  {
    [ 403, "AccessDenied" ] => [ :Rejected, "It does not let this access key write here. The key needs s3:PutObject in this bucket." ],
    [ 403, "InvalidAccessKeyId" ] => [ :Rejected, "It does not know this access key ID. Someone deleted the key, or turned it off." ],
    [ 403, "SignatureDoesNotMatch" ] => [ :Rejected, "The secret access key does not belong to this access key ID. Paste both again." ],
    [ 403, "RequestTimeTooSkewed" ] => [ :Rejected, "The clock of postie's server is wrong. Whoever runs this server sets it." ],
    [ 404, "NoSuchBucket" ] => [ :Rejected, "No bucket is at this URL." ],
    [ 400, "AuthorizationHeaderMalformed</Code><Region>eu-west-1</Region><Code>" ] => [ :Rejected, "The bucket is in eu-west-1, and the URL or Region here says something else." ],
    [ 301, "PermanentRedirect" ] => [ :Rejected, "The bucket is in another region, and the URL or Region here says something else." ],
    [ 409, "ConditionalRequestConflict" ] => [ :Retry, "Another write to this key was under way." ],
    [ 400, "RequestTimeout" ] => [ :Retry, "It does not take this message." ],
    [ 503, "SlowDown" ] => [ :Retry, "It failed on its side." ],
    [ 501, "NotImplemented" ] => [ :Rejected, "This store cannot write only where no object is yet (If-None-Match), and postie writes over nothing." ]
  }.each do |(status, code), (outcome, words)|
    test "#{code[/\w+/]} is #{outcome}, in words" do
      endpoint = start_endpoint { [ status, {}, [ "<?xml version=\"1.0\"?><Error><Code>#{code}</Code></Error>" ] ] }
      destination = build(bucket_url: "#{endpoint.url}/acme-events")

      answered = destination.deliver(a_message({ "body" => "a" }))

      assert_instance_of Destination.const_get(outcome), answered
      assert_equal "The bucket answered #{status} #{Rack::Utils::HTTP_STATUS_CODES[status]}. #{words}", destination.explain(status, answered.exchange.response_body)
    end
  end

  private
    def build(**setup) = Destination::S3.new(name: "archive", bucket_url: "https://acme-events.s3.us-east-1.amazonaws.com", **ACCESS_KEY, **setup)
    def bucket = build(bucket_url: "#{@store.url}/acme-events")
    def try_out(destination, event) = TestDelivery.new(destination:, event:, transform: { "mode" => "javascript", "code" => "return { body, key: `orders/${body.id}.json` }" }).deliver
end
