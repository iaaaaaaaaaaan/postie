require "test_helper"
require "test_helpers/sns_test_helper"

class HooksControllerTest < ActionDispatch::IntegrationTest
  include SnsTestHelper

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  test "a webhook becomes an event of its source" do
    freeze_time
    body = %( {"b" : 1,\t"a":"é\\u0000", "a":2}\n)

    send_webhook body

    assert_reply :accepted, "Accepted.\n"
    event = Event.sole
    assert_equal [ @source, body, Time.current, "json", nil ], [ event.source, event.body, event.created_at, event.read_as, event.raw_body ]
  end

  [ "application/json", "text/plain", "application/x-www-form-urlencoded", "multipart/form-data; boundary=a", "", nil ].each do |content_type|
    test "JSON is accepted with the content type #{content_type.inspect}" do
      body = '{"a":"%&=+;"}'

      send_webhook body, "CONTENT_TYPE" => content_type

      assert_response :accepted
      assert_equal body, Event.sole.body
    end
  end

  test "the headers of a webhook are stored with lowercase names" do
    send_webhook "{}", "CONTENT_TYPE" => "application/json", "X-GitHub-Event" => "push", "HTTP_X_HUB_SIGNATURE_256" => "sha256=ab"

    assert_equal({ "content-type" => "application/json", "content-length" => "2", "x-github-event" => "push", "x-hub-signature-256" => "sha256=ab" },
      Event.sole.headers.slice("content-type", "content-length", "x-github-event", "x-hub-signature-256"))
  end

  test "credentials are not stored" do
    cookies[:session_id] = "secret"
    send_webhook "{}", "Authorization" => "Bearer secret", "Proxy-Authorization" => "Basic secret"

    assert_response :accepted
    assert_no_match "secret", Event.sole.headers.to_json
  end

  test "a header that is not UTF-8 is stored without its invalid bytes" do
    send_webhook "{}", "X-Name" => "caf\xE9".b, "X-City" => "Zürich".b

    assert_response :accepted
    assert_equal [ "caf�", "Zürich" ], Event.sole.headers.values_at("x-name", "x-city")
  end

  test "a body of 25 MiB is accepted" do
    send_webhook json_of(25.megabytes)

    assert_response :accepted
    assert_equal 25.megabytes, Event.sole.body.bytesize
  end

  test "postie parses a webhook once, from its arrival to its answer" do
    body = { action: "opened", items: Array.new(1_000) { { id: it } } }.to_json

    assert_equal 1, parses_of(body) { send_webhook body }
    assert_response :accepted
  end

  test "a larger body is refused, and only its headers are kept" do
    send_webhook json_of(25.megabytes + 1), "X-Name" => "large"

    assert_refused :content_too_large, "The body is 1 Byte over the limit of 25 MiB.\n"
    refused = RefusedRequest.sole
    assert_nil refused.body
    assert_equal [ 25.megabytes + 1, "large" ], [ refused.size, refused.headers["x-name"] ]
  end

  test "a form of 25 MiB with JSON in its payload field is accepted" do
    json = %({"note":"#{"x" * (25.megabytes - 33)}"})
    form = "payload=#{CGI.escape(json)}"

    send_webhook form, "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_response :accepted
    event = Event.sole
    assert_equal [ 25.megabytes, "payload", true, true ], [ form.bytesize, event.read_as, event.body == json, event.raw_body == form ]
  end

  test "a larger form with parts is refused and kept like any other" do
    send_webhook "--x\r\ncontent-disposition: form-data; name=\"a\"\r\n\r\n#{"a" * 32.megabytes}\r\n--x--\r\n", "CONTENT_TYPE" => "multipart/form-data; boundary=x"

    assert_refused :content_too_large, "The body is 7 MB over the limit of 25 MiB.\n"
  end

  test "a body that is not in UTF-8 is refused" do
    send_webhook "\"\xFF\""

    assert_refused :bad_request, "The body is not in UTF-8.\n"
  end

  test "a form field cannot change the method of a webhook" do
    send_webhook "_method=delete&a=1", "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_response :accepted
    assert_equal({ "_method" => "delete", "a" => "1" }, Event.sole.payload)
  end

  %i[ get head put patch delete options ].each do |verb|
    test "#{verb.upcase} is refused" do
      process verb, hook_path(@source.token)

      assert_refused :method_not_allowed, ("Send the webhook with POST.\n" unless verb == :head)
      assert_equal "POST", response.headers["allow"]
    end
  end

  test "the check of a sender gets a 200, and makes no event" do
    @source.update!(kind: "sns")

    send_webhook confirmation.body, **confirmation.headers

    assert_reply :ok, ""
    assert_empty Event.all
  end

  test "Amazon SNS gets an answer that makes it send a message again only while postie cannot check it" do
    @source.update!(kind: "sns")
    message = notification

    send_webhook message.body.sub("Hello", "Bye"), **message.headers
    assert_refused :unauthorized, "The signature did not match.\n"

    Rails.cache.clear
    aws.pages.clear
    send_webhook message.body, **message.headers
    assert_refused :service_unavailable,
      "postie needs a certificate from sns.us-west-2.amazonaws.com to check the signature, and the answer was 404.\n"

    start_aws
    send_webhook message.body, **message.headers
    assert_reply :accepted, "Accepted.\n"
  end

  test "other requests go on while a message waits for its certificate, but not with a large body in memory" do
    @source.update!(kind: "sns")
    marks = 0
    env = { "puma.mark_as_io_bound" => -> { marks += 1 } }

    [ "Hello", "x" * Transform::LARGE_EVENT ].each do |text|
      message = notification(Message: text, MessageId: text.first)
      post hook_path(@source.token), params: message.body, headers: message.headers, env: env

      assert_response :accepted
    end

    assert_equal 1, marks
  end

  test "an outcome that postie has no answer for is no success" do
    source = Object.new
    source.define_singleton_method(:receive) { |webhook| :unknown }
    Source.define_singleton_method(:at) { |token| [ source, nil ] }

    assert_raises(RuntimeError) { send_webhook "{}" }
  ensure
    Source.singleton_class.remove_method :at
  end

  test "an event keeps the query" do
    post hook_path(@source.token, params: { a: "1 2" }), params: +"{}"

    assert_equal "a=1+2", Event.sole.query_string
  end

  test "only a webhook with the right signature becomes an event" do
    @source.update!(signature_check: "github")
    signature = "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", @source.signing_secret, "{}")}"

    send_webhook "{ }", "X-Hub-Signature-256" => signature
    assert_refused :unauthorized, "The signature did not match.\n"

    send_webhook "{}"
    assert_refused :unauthorized, "The x-hub-signature-256 header is missing.\n"

    send_webhook "{}", "X-Hub-Signature-256" => signature
    assert_reply :accepted, "Accepted.\n"
    assert_equal 2, @source.refused_requests.count
  end

  test "a refused request is kept without its credentials" do
    cookies[:session_id] = "secret"
    put hook_path(@source.token, a: 1), params: +"hello", headers: { "Authorization" => "Bearer secret", "X-Name" => "caf\xE9".b }

    refused = @source.refused_requests.sole
    assert_equal [ 405, "PUT", "a=1", "hello", 5, "caf�" ],
      [ refused.status, refused.request_method, refused.query_string, refused.body, refused.size, refused.headers["x-name"] ]
    assert_no_match "secret", refused.headers.to_json
  end

  test "an unknown URL is refused" do
    [ "unknown", "#{@source.token}/more", "#{@source.token}.json", @source.token.swapcase ].each do |token|
      send_webhook("{}", token:)
      assert_refused :not_found, "No source has this URL.\n"

      get hook_path(token)
      assert_response :not_found
    end
    assert_empty RefusedRequest.all
  end

  private
    def send_webhook(body, token: @source.token, **headers)
      post hook_path(token), params: body.dup, headers:
    end

    def json_of(size)
      "\"#{"a" * (size - 2)}\""
    end

    def assert_reply(status, message)
      assert_response status
      assert_equal message.to_s, response.body
      assert_equal "text/plain", response.media_type
      assert_nil response.headers["set-cookie"]
    end

    def assert_refused(status, message)
      assert_reply status, message
      assert_empty Event.all
    end
end
