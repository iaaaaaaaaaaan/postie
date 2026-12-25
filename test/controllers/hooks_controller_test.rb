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

  {
    "empty" => [ "", "The body is not JSON in UTF-8.\n" ],
    "broken JSON" => [ "{hello", "The body is not JSON in UTF-8.\n" ],
    "not UTF-8" => [ "\"\xFF\"", "The body is not in UTF-8.\n" ],
    "a text with a null character" => [ "hello\0", "The body has a null character.\n" ]
  }.each do |problem, (body, reason)|
    test "a body that is #{problem} is refused" do
      send_webhook body

      assert_refused :bad_request, reason
    end
  end

  test "a webhook that came before the secret is refused, and the answer says what to do" do
    @source.update!(signature_check: "stripe")

    send_webhook "{}"

    assert_refused :unauthorized, "postie had no secret to check stripe-signature with. Paste the endpoint's signing secret in the signature check of this source.\n"
  end

  test "a body of another type is refused" do
    send_webhook "<a/>", "CONTENT_TYPE" => "application/xml"

    assert_refused :unsupported_media_type, "The body came as application/xml. postie reads JSON, form fields and plain text.\n"
  end

  test "form fields become an event, and the raw body is kept" do
    send_webhook "Body=On+my+way&From=%2B14155550100&To=a&To=b", "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_reply :accepted, "Accepted.\n"
    event = Event.sole
    assert_equal({ "Body" => "On my way", "From" => "+14155550100", "To" => %w[ a b ] }, event.payload)
    assert_equal [ "form", "Body=On+my+way&From=%2B14155550100&To=a&To=b" ], [ event.read_as, event.raw_body ]
  end

  test "a form field cannot change the method of a webhook" do
    send_webhook "_method=delete&a=1", "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_response :accepted
    assert_equal [ "POST", { "_method" => "delete", "a" => "1" } ], Event.sole.then { [ it.request_method, it.payload ] }
  end

  test "a text can have what is too much in JSON" do
    text = "Order #{"7" * 1_001} #{"[" * 1_000_001}"
    send_webhook text, "CONTENT_TYPE" => "text/plain"

    assert_response :accepted
    assert_equal text, Event.sole.payload
  end

  test "a body with half of a character is text, or a refused request that the source keeps" do
    body = "[\"\\ud801#{"7" * 1000}\"]"
    send_webhook body, "CONTENT_TYPE" => "text/plain"
    send_webhook body, "CONTENT_TYPE" => "application/json"

    assert_equal [ body ], Event.all.map(&:payload)
    assert_equal [ [ 400, "The body is not JSON in UTF-8.", body ] ], @source.refused_requests.pluck(:status, :reason, :body)
  end

  test "a form can have what is too much in JSON" do
    value = "#{"7" * 1_001} #{"[" * 1_000_001}"
    send_webhook "order=#{value}", "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_response :accepted
    assert_equal({ "order" => value }, Event.sole.payload)
  end

  test "plain text becomes an event" do
    send_webhook "Deploy 2.10 is done", "CONTENT_TYPE" => "text/plain"

    assert_response :accepted
    event = Event.sole
    assert_equal [ "text", "Deploy 2.10 is done", "Deploy 2.10 is done" ], [ event.read_as, event.payload, event.raw_body ]
  end

  test "a text message gets an empty answer, because Twilio sends any text back to the person who wrote" do
    send_webhook "AccountSid=AC1&MessageSid=SM1&From=%2B14155550100&Body=Hello", "CONTENT_TYPE" => "application/x-www-form-urlencoded"

    assert_response :ok
    assert_equal [ "text/xml", "<Response/>" ], [ response.media_type, response.body ]
    assert_equal [ 200, "SMS from +14155550100", "SM1" ], Event.sole.values_at(:answer_status, :name, :sender_id)
  end

  test "Dropbox gets a 200, because it sends a webhook again after any other answer" do
    send_webhook '{"list_folder":{"accounts":["dbid:a"]}}'

    assert_reply :ok, "Accepted.\n"
  end

  test "a signature over the URL matches behind a proxy that hides the address" do
    @source.update!(signature_check: "twilio")
    @source.paste_signing_secret("auth token")
    signature = OpenSSL::HMAC.base64digest("SHA1", "auth token", "http://example.com/hooks/#{@source.token}?a=1Body2")

    post "http://10.0.0.7:3000#{hook_path(@source.token)}?a=1", params: +"Body=2", headers: { "X-Twilio-Signature" => signature }
    assert_response :accepted

    post "http://10.0.0.7:3000#{hook_path(@source.token)}?a=2", params: +"Body=2", headers: { "X-Twilio-Signature" => signature }
    assert_reply :unauthorized, "The signature did not match.\n"
  end

  %i[ get head put patch delete options ].each do |verb|
    test "#{verb.upcase} is refused" do
      process verb, hook_path(@source.token)

      assert_refused :method_not_allowed, ("Send the webhook with POST.\n" unless verb == :head)
      assert_equal "POST", response.headers["allow"]
    end
  end

  test "Trello's check of the URL gets a 200" do
    @source.update!(kind: "trello")

    head hook_path(@source.token)

    assert_response :ok
    assert_empty Event.all
  end

  test "Dropbox gets its challenge back as plain text, which no browser runs" do
    @source.update!(kind: "dropbox")

    get hook_path(@source.token, challenge: "<script>alert(1)</script>")

    assert_response :ok
    assert_equal [ "<script>alert(1)</script>", "text/plain", "nosniff" ], [ response.body, response.media_type, response.headers["x-content-type-options"] ]
  end

  test "Asana gets its secret back in the header" do
    @source.update!(kind: "asana")

    send_webhook "", "X-Hook-Secret" => "b537207f"

    assert_response :ok
    assert_equal [ "", "b537207f" ], [ response.body, response.headers["x-hook-secret"] ]
    assert_equal "b537207f", @source.reload.signing_secret
  end

  test "an event keeps the method and the query, and when postie stored it and answered" do
    post hook_path(@source.token, params: { a: "1 2" }), params: +"{}"

    event = Event.sole
    assert_equal [ "POST", "a=1+2" ], [ event.request_method, event.query_string ]
    assert_operator event.created_at, :<=, event.stored_at
    assert_operator event.stored_at, :<=, event.answered_at
  end

  test "an event has no answer until the server has sent it" do
    status, _, body = app.call(Rack::MockRequest.env_for(hook_path(@source.token), method: "POST", input: +"{}"))
    assert_equal [ 202, nil ], [ status, Event.sole.answered_at ]

    body.close
    assert Event.sole.answered_at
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
