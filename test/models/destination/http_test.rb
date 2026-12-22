require "test_helper"
require "test_helpers/endpoint_test_helper"

class Destination::HttpTest < ActiveSupport::TestCase
  include EndpointTestHelper

  URL = "https://api.example.com/webhooks"

  [ URL, "http://billing:3000", "http://10.0.0.7/hooks?team=a", "http://localhost:3901/", "http://[::1]:3901/a" ].each do |url|
    test "the URL #{url} is accepted" do
      assert Destination::Http.new(name: "billing", url:).valid?
    end
  end

  [ nil, "", "api.example.com", "ftp://example.com/", "https://", "https:///a", "javascript:alert(1)" ].each do |url|
    test "the URL #{url.inspect} is refused" do
      destination = Destination::Http.new(name: "billing", url:)

      assert destination.invalid?
      assert_equal [ "Endpoint URL must be an https:// or http:// URL with a host" ], destination.errors.full_messages
    end
  end

  [ "https://example.com/a b", "https://exa\nmple.com/", "https://example.com/a|b", "https://bücher.example/" ].each do |url|
    test "the URL #{url.inspect} is refused, since no request can use it" do
      destination = Destination::Http.new(name: "billing", url:)

      assert destination.invalid?
      assert_equal [ "Endpoint URL is not a URL that a request can use. Encode a character like | as %7C, and write a host like bücher.example with its xn-- name" ], destination.errors.full_messages
    end
  end

  test "a URL with a user and a password is refused, since the URL is shown" do
    destination = Destination::Http.new(name: "billing", url: "https://user:secret@example.com/")

    assert destination.invalid?
    assert_equal [ "Endpoint URL must not have a user and a password. Pick how postie signs in instead" ], destination.errors.full_messages
  end

  test "a URL with a fragment is refused, since no request carries one" do
    destination = Destination::Http.new(name: "billing", url: "https://example.com/hooks#orders")

    assert destination.invalid?
    assert_equal [ "Endpoint URL must not have a part after #. No request carries it" ], destination.errors.full_messages
  end

  {
    "another way" => [ { sign_in: "cookie" }, "Sign in is not included in the list" ],
    "a bearer token that is missing" => [ { sign_in: "bearer" }, "Token can't be blank" ],
    "a token on two lines" => [ { sign_in: "bearer", token: "a\r\nx-admin: 1" }, "Token must be one line" ],
    "a token with a null character" => [ { sign_in: "bearer", token: "a\0b" }, "Token must be one line" ],
    "a user with a colon" => [ { sign_in: "basic", user: "a:b", password: "c" }, "User must be one line without a colon" ],
    "a user longer than any key" => [ { sign_in: "basic", user: "a" * 4097, password: "c" }, "User is too long (maximum is 4096 characters)" ],
    "a header name with a space" => [ { sign_in: "header", header_name: "x api key", header_value: "a" }, "Header name must be letters, digits and dashes" ],
    "a header that postie sets" => [ { sign_in: "header", header_name: "Webhook-Signature", header_value: "a" }, "Header name is one that postie sets itself" ],
    "the header of the content type" => [ { sign_in: "header", header_name: "content-type", header_value: "a" }, "Header name is one that postie sets itself" ]
  }.each do |problem, (config, message)|
    test "a sign-in with #{problem} is refused" do
      destination = Destination::Http.new(name: "billing", url: URL, **config)

      assert destination.invalid?
      assert_equal [ message ], destination.errors.full_messages
    end
  end

  test "the most requests a second is a whole number up to 1000, or empty" do
    assert_equal [ nil, 1, 40, 1000 ], [ "", "1", "40", "1000" ].map { forward(url: URL, most_per_second: it).rate }

    %w[ 0 1001 2.5 -1 many ].each do |given|
      destination = Destination::Http.new(name: "billing", url: URL, most_per_second: given)

      assert destination.invalid?
      assert_equal [ "Most requests a second must be a whole number from 1 to 1000, or empty for no limit" ], destination.errors.full_messages
    end
  end

  test "each endpoint gets its own signing secret, which can be replaced" do
    first, second = Array.new(2) { forward(url: URL) }

    [ first, second ].each do |destination|
      assert_match(/\Awhsec_/, destination.signing_secret)
      assert_equal 24, Base64.strict_decode64(destination.signing_secret.delete_prefix("whsec_")).bytesize
    end
    assert_not_equal first.signing_secret, second.signing_secret
    assert_changes(-> { first.reload.signing_secret }) { first.replace_signing_secret }
  end

  test "a credential goes away with its sign-in" do
    destination = forward(url: URL, sign_in: "bearer", token: "secret")
    destination.update!(sign_in: "none")

    assert_equal %w[ sign_in signing_secret url ], destination.reload.config.keys.sort
  end

  test "the database has no readable secret" do
    destination = forward(url: URL, sign_in: "bearer", token: "a-secret-token")
    stored = Destination.connection.select_value("SELECT config FROM destinations WHERE id = #{destination.id}")

    assert_no_match(/a-secret-token|whsec_|#{Regexp.escape(destination.signing_secret.delete_prefix("whsec_").first(8))}/, stored)
  end

  test "a body that goes as the event came is JSON, which postie does not read again for its type" do
    endpoint = start_endpoint
    body = JSON.generate({ "items" => Array.new(50_000) { { "n" => it } } })
    event = sources(:github).events.create!(headers: {}, body:)
    sent = Transform.run_events(Transform.starter("http"), [ event ], "http").sole

    allocated = GC.stat(:total_allocated_objects)
    forward(url: endpoint.url).deliver(Destination::Message.new(id: "postie-7", payload: sent.payload, event:))

    assert_operator GC.stat(:total_allocated_objects) - allocated, :<, 50_000
    assert_equal [ body, "application/json" ], endpoint.requests.pop(true).then { [ it.body, it.headers["content-type"] ] }
  end

  test "a request has the body, where it came from, and a signature that the endpoint can check" do
    endpoint = start_endpoint
    destination = forward(url: "#{endpoint.url}/hooks?team=a")

    sent_at = Time.current
    travel_to(sent_at) { assert_instance_of Destination::Delivered, destination.deliver(sending_payload("body" => { "name" => "é < & 🎉", "amount" => 10 })) }

    request = endpoint.requests.pop(true)
    assert_equal [ "POST", "/hooks?team=a", '{"name":"é < & 🎉","amount":10}' ], [ request.method, request.path, request.body.dup.force_encoding("UTF-8") ]
    assert_equal [ "application/json", "postie/1.0", events(:push).id.to_s, "github", "postie-7" ], request.headers.values_at("content-type", "user-agent", "x-postie-event", "x-postie-source", "webhook-id")
    assert_equal sent_at.to_i.to_s, request.headers["webhook-timestamp"]
    assert signed?(request, destination.signing_secret)
    assert_not signed?(request, forward(url: URL).signing_secret)
    assert_nil request.headers["authorization"]
  end

  # The example that the public libraries for these headers test themselves with.
  test "the signature is the one that the public libraries make" do
    endpoint = start_endpoint
    destination = forward(url: endpoint.url)
    destination.update!(signing_secret: "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw")

    travel_to(Time.at(1614265330)) { destination.deliver(Destination::Message.new(id: "msg_p5jXN8AQM9LWM0D4loKWxJek", payload: { "body" => '{"test": 2432232314}' }, event: events(:push))) }

    assert_equal "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=", endpoint.requests.pop(true).headers["webhook-signature"]
  end

  {
    { sign_in: "bearer", token: "a/secret\"1" } => [ "authorization", "Bearer a/secret\"1", "Bearer ••••••••" ],
    { sign_in: "basic", user: "postie", password: "a-secret" } => [ "authorization", "Basic #{Base64.strict_encode64("postie:a-secret")}", "Basic ••••••••" ],
    { sign_in: "header", header_name: "X-Api-Key", header_value: "a-secret" } => [ "x-api-key", "a-secret", "••••••••" ]
  }.each do |config, (header, value, shown)|
    test "postie signs in with #{config[:sign_in]}, and keeps no credential" do
      endpoint = start_endpoint { |request| [ 400, {}, [ { got: request.headers, again: value }.to_json ] ] }

      exchange = forward(url: endpoint.url, **config).deliver(sending_payload("body" => { "said" => value })).exchange

      assert_equal value, endpoint.requests.pop(true).headers[header]
      assert_equal shown, exchange.request_headers[header]
      assert_no_match(/secret|#{Base64.strict_encode64("postie:a-secret")}/, exchange.to_h.to_json)
    end
  end

  test "a credential that a transform sets goes out, and is not kept either" do
    endpoint = start_endpoint

    credentials = %w[ authorization cookie x-api-key apikey x-auth-token x-auth x-client-secret x-functions-key ].index_with { "a-secret" }
    others = { "x-team" => "a", "x-author" => "b", "idempotency-key" => "c", "x-keyboard" => "d" }

    exchange = forward(url: endpoint.url).deliver(sending_payload("body" => "a", "headers" => credentials.merge(others))).exchange

    assert_equal credentials.merge(others), endpoint.requests.pop(true).headers.slice(*credentials.keys, *others.keys)
    assert_equal credentials.transform_values { "••••••••" }.merge(others), exchange.request_headers.slice(*credentials.keys, *others.keys)
  end

  {
    "Authorization" => [ "Bearer a/secret\"1", "a/secret\"1" ],
    "authorization" => [ "Basic #{Base64.strict_encode64("postie:a-secret")}", "a-secret" ],
    "Proxy-Authorization" => [ "Token token=\"a-secret\"", "a-secret" ],
    "cookie" => [ "team=a; session=a-secret", "a-secret" ],
    "x-api-key" => [ "a-secret", "a-secret" ]
  }.each do |header, (value, part)|
    test "a credential that a transform sets in #{header} is taken out of an answer that repeats it, whole or in part" do
      endpoint = start_endpoint { |request| [ 400, {}, [ { got: request.headers, again: part }.to_json ] ] }

      exchange = forward(url: endpoint.url).deliver(sending_payload("body" => { "said" => part }, "headers" => { header => value })).exchange

      assert_equal value, endpoint.requests.pop(true).headers[header.downcase]
      assert_match "[FILTERED]", exchange.response_body
      assert_no_match(/secret|#{Base64.strict_encode64("postie:a-secret")}/, exchange.to_h.to_json)
    end
  end

  # Many services take a key as the user, with any password.
  test "a key that is the user goes out, and is not kept either, whether the setup or a transform has it" do
    key = "sk_live_a-secret-key"
    basic = "Basic #{Base64.strict_encode64("#{key}:")}"
    endpoint = start_endpoint { [ 401, {}, [ "No such key: #{key}" ] ] }

    { { sign_in: "basic", user: key, password: "x" } => {}, {} => { "Authorization" => basic } }.each do |config, headers|
      exchange = forward(url: endpoint.url, **config).deliver(sending_payload("body" => { "said" => key }, "headers" => headers)).exchange

      assert_includes Base64.decode64(endpoint.requests.pop(true).headers["authorization"].delete_prefix("Basic ")), key
      assert_equal [ "Basic ••••••••", "No such key: [FILTERED]" ], [ exchange.request_headers["authorization"], exchange.response_body ]
      assert_no_match(/secret/, exchange.to_h.to_json)
    end
  end

  test "a user with the name of postie changes nothing else that postie shows" do
    endpoint = start_endpoint { [ 403, {}, [ "postie may not do this" ] ] }

    exchange = forward(url: "#{endpoint.url}/postie", sign_in: "basic", user: "postie", password: "a-secret").deliver(sending_payload("body" => "From postie")).exchange

    assert_equal [ "Basic ••••••••", "postie/1.0", "postie-7" ], exchange.request_headers.values_at("authorization", "user-agent", "webhook-id")
    assert_equal [ "POST #{endpoint.url}/postie", "From postie", "postie may not do this" ], [ exchange.request_line, exchange.request_body, exchange.response_body ]
  end

  # So many values in one event take the search for them past Regexp.timeout.
  test "a request goes out once, also when looking for its credentials takes too long, and what postie could not search it does not keep" do
    endpoint = start_endpoint { |request| [ 200, {}, [ request.headers["cookie"] ] ] }
    values = Array.new(4_600) { Digest::SHA256.hexdigest(it.to_s).first(8) }
    body = { "pad" => "Paid by Ada. " * 80_000, "said" => values.last }

    outcome = forward(url: endpoint.url).deliver(sending_payload("body" => body, "headers" => { "cookie" => values.map { "a=#{it}" }.join(";") }))

    assert_instance_of Destination::Delivered, outcome
    assert_equal 1, endpoint.requests.size
    assert_equal "[postie did not keep this text, because it took too long to look for credentials in it.]", outcome.exchange.request_body
    assert_not_includes outcome.exchange.to_h.to_json, values.last
  end

  # "1" is in most timestamps and bodies. Nobody could read an attempt without it.
  test "a credential of a few characters is masked where it signs in, and changes nothing else that postie shows" do
    endpoint = start_endpoint { [ 400, {}, [ "1 of 101" ] ] }
    short = [ { sign_in: "header", header_name: "X-Pass", header_value: "1" }, { sign_in: "bearer", token: "1" }, { sign_in: "basic", user: "a", password: "1" } ]

    travel_to Time.at(1111111111) do
      short.zip(%w[ x-pass authorization authorization ]) do |config, header|
        exchange = forward(url: endpoint.url, **config).deliver(sending_payload("body" => { "n" => 101 })).exchange

        assert_includes [ "••••••••", "Basic ••••••••" ], exchange.request_headers[header]
        assert_equal [ "1111111111", "POST #{endpoint.url}", '{"n":101}', "1 of 101" ], [ exchange.request_headers["webhook-timestamp"], exchange.request_line, exchange.request_body, exchange.response_body ]
      end
    end
  end

  test "a transform can set the method, a path under the URL, the body as text, and headers" do
    endpoint = start_endpoint
    destination = forward(url: "#{endpoint.url}/api/?key=1", sign_in: "bearer", token: "secret")

    destination.deliver sending_payload("body" => "a=1", "method" => "PUT", "path" => "/orders/42?full=1", "headers" => { "content-type" => "application/x-www-form-urlencoded", "X-Team" => "a", "Authorization" => "mine" })

    request = endpoint.requests.pop(true)
    assert_equal [ "PUT", "/api/orders/42?key=1&full=1", "a=1" ], [ request.method, request.path, request.body ]
    assert_equal [ "application/x-www-form-urlencoded", "a", "Bearer secret" ], request.headers.values_at("content-type", "x-team", "authorization")
    assert signed?(request, destination.signing_secret)
  end

  {
    { "a" => [] } => [ '{"a":[]}', "application/json" ], [] => [ "[]", "application/json" ], false => [ "false", "application/json" ], 0 => [ "0", "application/json" ],
    '{"a": 1.0,  "a": 2}' => [ '{"a": 1.0,  "a": 2}', "application/json" ], "Paid é" => [ "Paid é", "text/plain; charset=utf-8" ]
  }.each do |body, (sent, type)|
    test "the body #{body.inspect} goes as #{type}" do
      endpoint = start_endpoint

      forward(url: endpoint.url).deliver sending_payload("body" => body)

      request = endpoint.requests.pop(true)
      assert_equal [ sent, type ], [ request.body.dup.force_encoding("UTF-8"), request.headers["content-type"] ]
    end
  end

  {
    "no body" => [ {}, "The body is empty." ],
    "a blank body" => [ { "body" => " " }, "The body is empty." ],
    "a method postie does not send" => [ { "method" => "CONNECT" }, "The method is POST, PUT, PATCH or DELETE." ],
    "headers that are a list" => [ { "headers" => [ "x-a" ] }, "Headers are an object of names and values." ],
    "a header of postie" => [ { "headers" => { "Webhook-Id" => "1" } }, "postie sets webhook-id itself." ],
    "a header name that is none" => [ { "headers" => { "a: b" => "1" } }, '"a: b" is not a header name.' ],
    "a header on two lines" => [ { "headers" => { "x-a" => "1\r\nx-b: 2" } }, "The header x-a must be one line." ],
    "more headers than a server takes" => [ { "headers" => { "x-a" => "a" * 40_000, "x-b" => "b" * 40_000 } }, "The headers are larger than 64 KB." ],
    "a path that climbs" => [ { "path" => "/orders/../admin" }, "The path goes under the endpoint URL, like /orders/42." ],
    "a path that climbs in disguise" => [ { "path" => "/orders/%2e%2E%2fadmin" }, "The path goes under the endpoint URL, like /orders/42." ],
    "another host as the path" => [ { "path" => "https://example.com/" }, "The path goes under the endpoint URL, like /orders/42." ],
    "a path with a space" => [ { "path" => "/a b" }, "The path goes under the endpoint URL, like /orders/42." ],
    "a path with a broken escape" => [ { "path" => "/%zz" }, "The path goes under the endpoint URL, like /orders/42." ]
  }.each do |problem, (payload, error)|
    test "#{problem} sends nothing" do
      endpoint = start_endpoint
      payload = { "body" => "a" }.merge(payload) if payload.any?

      assert_equal error, assert_raises(Destination::Unsendable) { forward(url: endpoint.url).deliver(sending_payload(payload)) }.message
      assert_empty endpoint.requests
    end
  end

  test "a path that looks like a host stays a path" do
    endpoint = start_endpoint

    forward(url: endpoint.url).deliver sending_payload("body" => "a", "path" => "//example.com/a")

    assert_equal "/example.com/a", endpoint.requests.pop(true).path
  end

  test "a path that is only a query leaves the path of the endpoint as it is" do
    endpoint = start_endpoint

    forward(url: "#{endpoint.url}/hooks").deliver sending_payload("body" => "a", "path" => "?full=1")

    assert_equal "/hooks?full=1", endpoint.requests.pop(true).path
  end

  { 200 => :Delivered, 201 => :Delivered, 204 => :Delivered, 302 => :Rejected, 400 => :Rejected, 401 => :Rejected, 404 => :Rejected, 429 => :Retry, 503 => :Retry }.each do |status, outcome|
    test "an answer of #{status} is #{outcome}" do
      endpoint = start_endpoint { [ status, { "location" => "/elsewhere" }, [] ] }

      assert_instance_of Destination.const_get(outcome), forward(url: endpoint.url).deliver(sending_payload("body" => "a"))
      assert_equal 1, endpoint.requests.size
    end
  end

  test "a redirect takes no credential to another place" do
    other = start_endpoint
    endpoint = start_endpoint { [ 307, { "location" => other.url }, [] ] }

    assert_instance_of Destination::Rejected, forward(url: endpoint.url, sign_in: "bearer", token: "a-secret").deliver(sending_payload("body" => "a"))
    assert_equal [ 1, 0 ], [ endpoint, other ].map { it.requests.size }
  end

  %w[ POST PUT PATCH DELETE ].each do |method|
    test "a #{method} that gets no answer in time goes out once" do
      late = Queue.new
      endpoint = start_endpoint { late.pop.then { [ 200, {}, [] ] } }

      stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 0.3 }) do
        outcome = forward(url: endpoint.url).deliver(sending_payload("body" => "a", "method" => method))

        assert_instance_of Destination::Retry, outcome
        assert_equal "The endpoint did not answer in time.", outcome.exchange.error
      end
      assert_equal [ method ], Array.new(endpoint.requests.size) { endpoint.requests.pop.method }
    ensure
      late.close
    end
  end

  test "an answer that never ends is read for a while, and then counts as it came" do
    endless = Enumerator.new { |chunks| loop { chunks << "more " * 1_000 } }
    endpoint = start_endpoint { [ 200, {}, endless ] }

    outcome = Timeout.timeout(5) { forward(url: endpoint.url).deliver(sending_payload("body" => "a")) }

    assert_instance_of Destination::Delivered, outcome
    assert_operator outcome.exchange.response_body.bytesize, :<, 1.megabyte
  end

  test "an answer that trickles is read until the time for an answer is over" do
    slow = Enumerator.new { |chunks| loop { chunks << "."; sleep 0.05 } }
    endpoint = start_endpoint { [ 200, {}, slow ] }

    stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 1 }) do
      assert_instance_of Destination::Delivered, Timeout.timeout(5) { forward(url: endpoint.url).deliver(sending_payload("body" => "a")) }
    end
  end

  private
    def sending_payload(payload) = Destination::Message.new(id: "postie-7", payload:, event: events(:push))
end
