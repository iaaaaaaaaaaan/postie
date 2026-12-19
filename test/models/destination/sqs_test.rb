require "test_helper"
require "test_helpers/aws_test_helper"

class Destination::SqsTest < ActiveSupport::TestCase
  include AwsTestHelper

  URL = "https://sqs.eu-west-1.amazonaws.com/123456789012/orders.fifo"

  # A case of the test suite that AWS publishes for its signers, so the check of these tests is AWS's and not postie's.
  # https://github.com/awslabs/aws-c-auth/tree/main/tests/aws-signing-test-suite/v4/post-x-www-form-urlencoded
  test "the check of a signature agrees with AWS" do
    headers = {
      "content-type" => "application/x-www-form-urlencoded", "host" => "example.amazonaws.com", "content-length" => "13", "x-amz-date" => "20150830T123600Z",
      "x-amz-content-sha256" => "9095672bbd1f56dfc5b65f3e153adc8731a4a654192329106275f4c7b24d0b6e",
      "authorization" => "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, SignedHeaders=content-length;content-type;host;x-amz-content-sha256;x-amz-date, Signature=d3875051da38690788ef43de4db0d8f280229d82040bfac253562e56c3f20e0b"
    }

    assert signed_with?(SECRET, FakeEndpoint::Received.new("POST", "/", headers, "Param1=value1"))
    assert_not signed_with?(SECRET, FakeEndpoint::Received.new("POST", "/", headers, "Param1=value2"))
  end

  test "a queue takes a URL of Amazon SQS and an access key" do
    [ {}, { queue_url: "https://sqs.cn-north-1.amazonaws.com.cn/123456789012/a-b_c" } ].each { |setup| assert build(**setup).valid?, setup.inspect }
  end

  {
    "Queue URL must look like https://sqs.us-east-1.amazonaws.com/123456789012/orders" => [ "", "http://sqs.us-east-1.amazonaws.com/123456789012/a", "https://sqs.us-east-1.amazonaws.com/123456789012/#{"a" * 81}", "https://sqs.us-east-1.amazonaws.com/1234/a", "https://sqs.us-east-1.amazonaws.com.example.com/123456789012/a", "https://sqs.us-east-1.amazonaws.com/123456789012/a\nb" ].map { { queue_url: it } },
    "Access key ID must start with AKIA and have 20 characters" => [ "", "AKIA123", "AKIAIOSFODNN7EXAMPLE\nx: 1" ].map { { access_key_id: it } },
    "Access key ID must not be a temporary one. A key that starts with ASIA ends within hours" => [ { access_key_id: "ASIAIOSFODNN7EXAMPLE" } ],
    "Secret access key must be letters, digits and marks, without spaces" => [ "", "a b c d e f", "secretsecret\r\nx: 1", "\u200bsecretsecret" ].map { { secret_access_key: it } }
  }.each do |error, setups|
    test "a setup is refused: #{error}" do
      setups.each do |setup|
        destination = build(**setup)

        assert destination.invalid?, setup.inspect
        assert_equal [ error ], destination.errors.full_messages
      end
    end
  end

  test "a message goes to a FIFO queue signed, with its group and the ID of its delivery" do
    endpoint = start_endpoint
    event = sources(:github).events.create!(headers: {}, body: '{"id":7}')

    outcome = queue("orders.fifo", endpoint).deliver(a_message({ "body" => { "id" => 7 }, "group" => "cus_1" }, event:))

    request = endpoint.requests.pop(true)
    assert_instance_of Destination::Delivered, outcome
    assert signed_with?(SECRET, request)
    assert_equal [ "AKIAIOSFODNN7EXAMPLE", "us-east-1", "sqs" ], scope_of(request)
    assert_equal [ "POST", "/", "application/x-amz-json-1.0", "AmazonSQS.SendMessage" ], [ request.method, request.path, *request.headers.values_at("content-type", "x-amz-target") ]
    assert_equal({
      "QueueUrl" => "#{endpoint.url}/123456789012/orders.fifo", "MessageBody" => '{"id":7}', "MessageGroupId" => "cus_1", "MessageDeduplicationId" => "postie-7",
      "MessageAttributes" => { "postie-event" => event.id.to_s, "postie-source" => "github", "postie-delivery" => "postie-7" }.transform_values { { "DataType" => "String", "StringValue" => it } }
    }, JSON.parse(request.body))
  end

  test "a FIFO queue orders by the source when the flow names no group, and a standard queue has no deduplication ID" do
    sources(:github).update!(name: "Ünicode & Co")

    assert_equal [ "unicode-co", "postie-7" ], sent_to(build).values_at("MessageGroupId", "MessageDeduplicationId")
    assert_equal [ nil, nil ], sent_to(build(queue_url: URL.delete_suffix(".fifo"))).values_at("MessageGroupId", "MessageDeduplicationId")
    assert_equal [ "a", nil ], sent_to(build(queue_url: URL.delete_suffix(".fifo")), "group" => "a").values_at("MessageGroupId", "MessageDeduplicationId")
    sources(:github).update!(name: "★")
    assert_equal "postie", sent_to(build)["MessageGroupId"]
  end

  test "the request goes to the region of the queue, and its preview says what is beside the body" do
    preview = build.preview(a_message({ "body" => "a" }))

    assert_equal "POST https://sqs.eu-west-1.amazonaws.com/", preview[:request_line]
    assert_match %r{/eu-west-1/sqs/aws4_request, SignedHeaders=.*, Signature=••••••••\z}, preview[:request_headers]["authorization"]
    assert_equal({ "Queue" => "orders.fifo", "Group" => "github", "Deduplication ID" => "postie-7", "postie-event" => events(:push).id.to_s, "postie-source" => "github", "postie-delivery" => "postie-7" }, preview[:about])
  end

  {
    "a control character" => [ { "body" => "a\u0001b" }, "The body has a character that a queue cannot hold, such as a control character." ],
    "more than a queue takes" => [ { "body" => "é" * 524_288 }, "The message is larger than the 1 MiB that a queue takes." ],
    "a group with a space" => [ { "body" => "a", "group" => "a b" }, "A group is at most 128 letters, digits and marks, without spaces." ],
    "no body" => [ { "body" => " " }, "The body is empty." ]
  }.each do |problem, (payload, error)|
    test "#{problem} sends nothing" do
      endpoint = start_endpoint

      assert_equal error, assert_raises(Destination::Unsendable) { queue("orders", endpoint).deliver(a_message(payload)) }.message
      assert_empty endpoint.requests
    end
  end

  # SQS answers almost everything with 400, and names the error in the body.
  {
    [ 400, "com.amazonaws.sqs#QueueDoesNotExist" ] => [ :Rejected, "No queue is at this URL. Someone deleted it, or it is in another region." ],
    [ 400, "com.amazonaws.sqs#InvalidMessageContents" ] => [ :Rejected, "The message has a character that a queue cannot hold." ],
    [ 400, "com.amazon.coral.service#AccessDeniedException" ] => [ :Rejected, "It does not let this access key send to the queue. The key needs sqs:SendMessage there." ],
    [ 403, "com.amazon.coral.service#InvalidClientTokenId" ] => [ :Rejected, "It does not know this access key ID. Someone deleted the key, or turned it off." ],
    [ 403, "com.amazon.coral.service#SignatureDoesNotMatch" ] => [ :Rejected, "The secret access key does not belong to this access key ID. Paste both again." ],
    [ 400, "com.amazonaws.sqs#KmsAccessDenied" ] => [ :Rejected, "The access key may not use the KMS key of the queue. It needs kms:GenerateDataKey and kms:Decrypt." ],
    [ 400, "com.amazonaws.sqs#RequestThrottled" ] => [ :Retry, "It asked postie to slow down." ],
    [ 403, "com.amazon.coral.service#ThrottlingException" ] => [ :Retry, "It asked postie to slow down." ],
    [ 400, "com.amazonaws.sqs#UnsupportedOperation" ] => [ :Rejected, "It does not take this message." ],
    [ 500, "com.amazonaws.sqs#InternalFailure" ] => [ :Retry, "It failed on its side." ]
  }.each do |(status, type), (outcome, words)|
    test "#{type} is #{outcome}, in words" do
      endpoint = start_endpoint { [ status, {}, [ { __type: type, message: "no" }.to_json ] ] }
      destination = queue("orders", endpoint)

      answered = destination.deliver(a_message({ "body" => "a" }))

      assert_instance_of Destination.const_get(outcome), answered
      assert_equal "SQS answered #{status} #{Rack::Utils::HTTP_STATUS_CODES[status]}. #{words}", destination.explain(status, answered.exchange.response_body)
    end
  end

  # What signs a request is in ordinary words of it too: the names of the headers, the region, the service.
  test "the secret and the signature are in nothing that postie keeps, and the other words are" do
    endpoint = start_endpoint { |request| [ 400, {}, [ { __type: "a#InvalidSignatureException", message: "#{SECRET} #{request.headers["authorization"]} host sqs content-type" }.to_json ] ] }

    exchange = queue("orders", endpoint).deliver(a_message({ "body" => "host sqs us-east-1 content-type x-amz-date" })).exchange

    assert_not_includes exchange.to_h.to_json, SECRET
    assert_not_includes exchange.to_h.to_json, endpoint.requests.pop(true).headers["authorization"][/\h{64}\z/]
    assert_equal "host sqs us-east-1 content-type x-amz-date", JSON.parse(exchange.request_body)["MessageBody"]
    assert_match(/\[FILTERED\].*Credential=AKIAIOSFODNN7EXAMPLE.*Signature=\[FILTERED\] host sqs content-type/, exchange.response_body)
  end

  private
    def build(**setup) = Destination::Sqs.new(name: "orders", queue_url: URL, **ACCESS_KEY, **setup)
    def queue(name, endpoint) = build(queue_url: "#{endpoint.url}/123456789012/#{name}").tap(&:save!)
    def sent_to(destination, **payload) = JSON.parse(destination.preview(a_message({ "body" => "a", **payload.stringify_keys }, event: events(:push).reload))[:request_body])
end
