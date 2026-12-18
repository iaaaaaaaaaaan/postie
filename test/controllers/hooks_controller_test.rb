require "test_helper"

class HooksControllerTest < ActionDispatch::IntegrationTest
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
    assert_equal [ @source, body, Time.current ], [ event.source, event.body, event.created_at ]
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
    send_webhook "{}", "CONTENT_TYPE" => "application/json", "X-GitHub-Event" => "push", "HTTP_X_SIGNATURE" => "sha256=ab"

    assert_equal({ "content-type" => "application/json", "content-length" => "2", "x-github-event" => "push", "x-signature" => "sha256=ab" },
      Event.sole.headers.slice("content-type", "content-length", "x-github-event", "x-signature"))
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

  test "a body of 10 MiB is accepted" do
    send_webhook json_of(10.megabytes)

    assert_response :accepted
    assert_equal 10.megabytes, Event.sole.body.bytesize
  end

  test "a larger body is refused" do
    send_webhook json_of(10.megabytes + 1)

    assert_refused :content_too_large, "The body is larger than 10 MiB.\n"
  end

  {
    "empty" => "",
    "not JSON" => "hello",
    "a form" => "payload=%7B%7D",
    "not UTF-8" => "\"\xFF\""
  }.each do |problem, body|
    test "a body that is #{problem} is refused" do
      send_webhook body

      assert_refused :bad_request, "The body is not JSON in UTF-8.\n"
    end
  end

  %i[ get head put patch delete options ].each do |verb|
    test "#{verb.upcase} is refused" do
      process verb, hook_path(@source.token)

      assert_refused :method_not_allowed, ("Send the webhook with POST.\n" unless verb == :head)
      assert_equal "POST", response.headers["allow"]
    end
  end

  test "an unknown URL is refused" do
    [ "unknown", "#{@source.token}/more", "#{@source.token}.json", @source.token.swapcase ].each do |token|
      send_webhook("{}", token:)
      assert_refused :not_found, "No source has this URL.\n"

      get hook_path(token)
      assert_response :not_found
    end
  end

  test "a new URL replaces the old one" do
    old_token = @source.token
    @source.regenerate_token

    send_webhook("{}", token: old_token)
    assert_refused :not_found, "No source has this URL.\n"

    send_webhook "{}"
    assert_response :accepted
  end

  test "the URL of a deleted source is refused" do
    @source.destroy!

    send_webhook "{}"

    assert_refused :not_found, "No source has this URL.\n"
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
