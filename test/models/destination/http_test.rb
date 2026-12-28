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
    "a header that has the name of postie" => [ { sign_in: "header", header_name: "X-Postie-Event", header_value: "a" }, "Header name is one that postie sets itself" ],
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

  test "a URL that postie cannot read is not in the error" do
    signing_secret = StandardWebhooks.new_secret
    destination = Destination::Http.new(id: 7, url: "https://example.com/a-secret|path", signing_secret:)

    error = assert_raises(ArgumentError) { destination.preview(carrying("a")) }

    assert_equal [ "postie cannot read the URL of destination 7.", nil ], [ error.message, error.cause ]
  end

  test "each endpoint gets its own signing secret, which can be replaced" do
    first, second = Array.new(2) { forward(url: URL) }

    assert_not_equal first.signing_secret, second.signing_secret
    assert_changes(-> { first.reload.signing_secret }) { first.replace_signing_secret }
  end

  test "a credential goes away with its sign-in" do
    destination = forward(url: URL, sign_in: "bearer", token: "secret")
    destination.update!(sign_in: "none")

    assert_equal %w[ sign_in signing_secret url ], destination.reload.config.keys.sort
  end

  test "a body that goes as the event came is JSON, which postie does not read again for its type" do
    endpoint = start_endpoint
    body = JSON.generate({ "items" => Array.new(50_000) { { "n" => it } } })
    event = sources(:github).events.create!(headers: {}, body:)
    sent = Transform.run_event(Transform.starter("http"), event, "http")

    allocated = GC.stat(:total_allocated_objects)
    forward(url: endpoint.url).deliver(Destination::Message.new(id: "postie-7", payload: sent.payload, event:))

    assert_operator GC.stat(:total_allocated_objects) - allocated, :<, 50_000
    assert_equal [ body, "application/json" ], endpoint.requests.pop(true).then { [ it.body, it.headers["content-type"] ] }
  end

  test "a request has the body, where it came from, and a signature that the endpoint can check" do
    endpoint = start_endpoint
    destination = forward(url: "#{endpoint.url}/hooks?team=a")

    sent_at = Time.current
    travel_to(sent_at) { assert_instance_of Destination::Delivered, destination.deliver(carrying('{"name":"é < & 🎉","amount":10}')) }

    request = endpoint.requests.pop(true)
    assert_equal [ "POST", "/hooks?team=a", '{"name":"é < & 🎉","amount":10}' ], [ request.method, request.path, request.body.dup.force_encoding("UTF-8") ]
    assert_equal [ "application/json", "postie/1.0", events(:push).id.to_s, "github", "postie-7" ], request.headers.values_at("content-type", "user-agent", "x-postie-event", "x-postie-source", "webhook-id")
    assert_equal sent_at.to_i.to_s, request.headers["webhook-timestamp"]
    assert signed?(request, destination.signing_secret)
    assert_not signed?(request, forward(url: URL).signing_secret)
    assert_nil request.headers["authorization"]
  end

  {
    { sign_in: "bearer", token: "a/secret\"1" } => [ "authorization", "Bearer a/secret\"1", "Bearer ••••••••" ],
    { sign_in: "basic", user: "postie", password: "a-secret" } => [ "authorization", "Basic #{Base64.strict_encode64("postie:a-secret")}", "Basic ••••••••" ],
    { sign_in: "header", header_name: "X-Api-Key", header_value: "a-secret" } => [ "x-api-key", "a-secret", "••••••••" ]
  }.each do |config, (header, value, shown)|
    test "postie signs in with #{config[:sign_in]}, and keeps no credential" do
      endpoint = start_endpoint { |request| [ 400, {}, [ { got: request.headers, again: value }.to_json ] ] }

      exchange = forward(url: endpoint.url, **config).deliver(carrying({ said: value }.to_json)).exchange

      assert_equal value, endpoint.requests.pop(true).headers[header]
      assert_equal shown, exchange.request_headers[header]
      assert_no_match(/secret|#{Base64.strict_encode64("postie:a-secret")}/, exchange.to_h.to_json)
    end
  end

  {
    "Authorization" => [ "Bearer a/secret\"1", "a/secret\"1" ],
    "authorization" => [ "Basic #{Base64.strict_encode64("postie:a-secret")}", "a-secret" ],
    "AUTHORIZATION" => [ "Basic #{Base64.strict_encode64("sk_live_a-secret-key:")}", "sk_live_a-secret-key" ],
    "Proxy-Authorization" => [ "Token token=\"a-secret\"", "a-secret" ],
    "cookie" => [ "team=a; session=a-secret", "a-secret" ],
    "x-api-key" => [ "a-secret", "a-secret" ]
  }.each do |header_name, (header_value, part)|
    test "a credential in the header #{header_name} is taken out of an answer that repeats it, whole or in part" do
      endpoint = start_endpoint { |request| [ 400, {}, [ { got: request.headers, again: part }.to_json ] ] }

      exchange = forward(url: endpoint.url, sign_in: "header", header_name:, header_value:).deliver(carrying({ said: part }.to_json)).exchange

      assert_equal header_value, endpoint.requests.pop(true).headers[header_name.downcase]
      assert_match "[FILTERED]", exchange.response_body
      assert_no_match(/secret|#{Base64.strict_encode64("postie:a-secret")}/, exchange.to_h.to_json)
    end
  end

  test "each secret is taken out of an answer that has it alone, all of it, however its slashes are written" do
    destination = nil
    endpoint = start_endpoint do
      repeated = [
        destination.user,
        destination.password,
        destination.password.gsub("/", "\\/"),
        destination.signing_secret,
        destination.signing_secret.delete_prefix("whsec_")
      ]
      [ 400, {}, [ repeated.join(", ") ] ]
    end
    destination = forward(
      url: endpoint.url,
      sign_in: "basic",
      user: "a/key/of/16/characters",
      password: "a/key/of/16/characters/and/more"
    )

    exchange = destination.deliver(carrying("a")).exchange

    assert_equal Array.new(5, "[FILTERED]").join(", "), exchange.response_body
  end

  # Many services take a key as the user, with any password.
  test "a key that is the user goes out, and is not kept either" do
    key = "sk_live_a-secret-key"
    endpoint = start_endpoint { [ 401, {}, [ "No such key: #{key}" ] ] }

    exchange = forward(url: endpoint.url, sign_in: "basic", user: key, password: "x").deliver(carrying({ said: key }.to_json)).exchange

    assert_equal "Basic #{Base64.strict_encode64("#{key}:x")}", endpoint.requests.pop(true).headers["authorization"]
    assert_equal [ "Basic ••••••••", "No such key: [FILTERED]" ], [ exchange.request_headers["authorization"], exchange.response_body ]
    assert_no_match(/secret/, exchange.to_h.to_json)
  end

  test "a key that a bearer token names is taken out of an answer that has it alone" do
    endpoint = start_endpoint { [ 401, {}, [ "No such key: a-secret-key" ] ] }
    destination = forward(url: endpoint.url, sign_in: "bearer", token: 'token="a-secret-key"')

    exchange = destination.deliver(carrying("a")).exchange

    assert_equal "No such key: [FILTERED]", exchange.response_body
  end

  test "the spaces that a person pastes around a secret are no part of it" do
    endpoint = start_endpoint { [ 401, {}, [ "No such key: a-key-of-16-characters" ] ] }
    spaced = { user: " a-key-of-16-characters ", password: "\ta-password\n" }
    destination = forward(url: endpoint.url, sign_in: "basic", **spaced)

    exchange = destination.deliver(carrying("a")).exchange

    sign_in = Base64.strict_encode64("a-key-of-16-characters:a-password")
    assert_equal "Basic #{sign_in}", endpoint.requests.pop(true).headers["authorization"]
    assert_equal "No such key: [FILTERED]", exchange.response_body
  end

  test "a user with the name of postie changes nothing else that postie shows" do
    endpoint = start_endpoint { [ 403, {}, [ "postie may not do this" ] ] }

    exchange = forward(url: "#{endpoint.url}/postie", sign_in: "basic", user: "postie", password: "a-secret").deliver(carrying("From postie")).exchange

    assert_equal [ "Basic ••••••••", "postie/1.0", "postie-7" ], exchange.request_headers.values_at("authorization", "user-agent", "webhook-id")
    assert_equal [ "POST #{endpoint.url}/postie", "From postie", "postie may not do this" ], [ exchange.request_line, exchange.request_body, exchange.response_body ]
  end

  # Many values in one header take the search for them in a long text past Regexp.timeout.
  test "a request goes out once, also when looking for its credentials takes too long, and what postie could not search it does not keep" do
    endpoint = start_endpoint { |request| [ 200, {}, [ request.headers["cookie"] ] ] }
    values = Array.new(370) { Digest::SHA256.hexdigest(it.to_s).first(8) }
    destination = forward(url: endpoint.url, sign_in: "header", header_name: "cookie", header_value: values.map { "a=#{it}" }.join(";"))

    timeout, Regexp.timeout = Regexp.timeout, 0.02
    outcome = destination.deliver(carrying("#{"Paid by Ada. " * 80_000}#{values.last}"))

    assert_instance_of Destination::Delivered, outcome
    assert_equal 1, endpoint.requests.size
    assert_equal "[postie did not keep this text, because it took too long to look for credentials in it.]", outcome.exchange.request_body
    assert_not_includes outcome.exchange.to_h.to_json, values.last
  ensure
    Regexp.timeout = timeout
  end

  # "1" is in most timestamps and bodies. Nobody could read an attempt without it.
  test "a credential of a few characters is masked where it signs in, and changes nothing else that postie shows" do
    endpoint = start_endpoint { [ 400, {}, [ "1 of 101" ] ] }
    short = [ { sign_in: "header", header_name: "X-Pass", header_value: "1" }, { sign_in: "bearer", token: "1" }, { sign_in: "basic", user: "a", password: "1" } ]

    travel_to Time.at(1111111111) do
      short.zip(%w[ x-pass authorization authorization ]) do |config, header|
        exchange = forward(url: endpoint.url, **config).deliver(carrying('{"n":101}')).exchange

        assert_includes [ "••••••••", "Basic ••••••••" ], exchange.request_headers[header]
        assert_equal [ "1111111111", "POST #{endpoint.url}", '{"n":101}', "1 of 101" ], [ exchange.request_headers["webhook-timestamp"], exchange.request_line, exchange.request_body, exchange.response_body ]
      end
    end
  end

  { '{"a": 1.0,  "a": 2}' => "application/json", "0" => "application/json", "Paid é" => "text/plain; charset=utf-8" }.each do |body, type|
    test "the body #{body.inspect} goes as #{type}" do
      endpoint = start_endpoint

      forward(url: endpoint.url).deliver carrying(body)

      request = endpoint.requests.pop(true)
      assert_equal [ body, type ], [ request.body.dup.force_encoding("UTF-8"), request.headers["content-type"] ]
    end
  end

  { 200 => :Delivered, 201 => :Delivered, 204 => :Delivered, 302 => :Rejected, 400 => :Rejected, 401 => :Rejected, 404 => :Rejected, 429 => :Retry, 503 => :Retry }.each do |status, outcome|
    test "an answer of #{status} is #{outcome}" do
      endpoint = start_endpoint { [ status, { "location" => "/elsewhere" }, [] ] }

      assert_instance_of Destination.const_get(outcome), forward(url: endpoint.url).deliver(carrying("a"))
      assert_equal 1, endpoint.requests.size
    end
  end

  test "a redirect takes no credential to another place" do
    other = start_endpoint
    endpoint = start_endpoint { [ 307, { "location" => other.url }, [] ] }

    assert_instance_of Destination::Rejected, forward(url: endpoint.url, sign_in: "bearer", token: "a-secret").deliver(carrying("a"))
    assert_equal [ 1, 0 ], [ endpoint, other ].map { it.requests.size }
  end

  test "a request that gets no answer in time goes out once" do
    late = Queue.new
    endpoint = start_endpoint { late.pop.then { [ 200, {}, [] ] } }

    stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 0.3 }) do
      outcome = forward(url: endpoint.url).deliver(carrying("a"))

      assert_instance_of Destination::Retry, outcome
      assert_equal "The endpoint did not answer in time.", outcome.exchange.error
    end
    assert_equal 1, endpoint.requests.size
  ensure
    late.close
  end

  test "an answer that never ends is read for a while, and then counts as it came" do
    endless = Enumerator.new { |chunks| loop { chunks << "more " * 1_000 } }
    endpoint = start_endpoint { [ 200, {}, endless ] }

    outcome = Timeout.timeout(5) { forward(url: endpoint.url).deliver(carrying("a")) }

    assert_instance_of Destination::Delivered, outcome
    assert_operator outcome.exchange.response_body.bytesize, :<, 1.megabyte
  end

  test "an answer that trickles is read until the time for an answer is over" do
    slow = Enumerator.new { |chunks| loop { chunks << "."; sleep 0.05 } }
    endpoint = start_endpoint { [ 200, {}, slow ] }

    stub_const(Destination::OverHttp, :TIMEOUTS, { read_timeout: 1 }) do
      assert_instance_of Destination::Delivered, Timeout.timeout(5) { forward(url: endpoint.url).deliver(carrying("a")) }
    end
  end

  private
    def carrying(body) = Destination::Message.new(id: "postie-7", payload: { "body" => body }, event: events(:push))
end
