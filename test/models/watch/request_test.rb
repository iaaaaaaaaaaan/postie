require "test_helper"
require "test_helpers/endpoint_test_helper"

class Watch::RequestTest < ActiveSupport::TestCase
  include EndpointTestHelper

  test "an answer has the body and what tells whether it changed" do
    site = start_endpoint { [ 200, { "etag" => 'W/"1"', "last-modified" => "Fri, 18 Dec 2026 00:00:00 GMT" }, [ "[]" ] ] }

    answer = answer_of(site.url)

    assert_equal [ 200, "[]", 'W/"1"', "Fri, 18 Dec 2026 00:00:00 GMT" ], answer.to_h.values
    request = site.requests.pop
    assert_equal [ "GET", "postie/1.0" ], [ request.method, request.headers["user-agent"] ]
    assert_nil request.headers["if-none-match"]
  end

  test "what tells whether it changed is left out when postie could not send it back" do
    site = start_endpoint { |request| [ 200, { "etag" => request.path == "/long" ? "a" * 1001 : "\xE9".b }, [ "[]" ] ] }

    assert_equal [ nil, nil ], [ answer_of("#{site.url}/long").etag, answer_of(site.url).etag ]
  end

  test "it asks only for a change, and nothing changed" do
    site = start_endpoint { [ 304, {}, [] ] }

    assert_predicate answer_of(site.url, etag: '"1"', last_modified: "Fri, 18 Dec 2026 00:00:00 GMT"), :unchanged?
    assert_equal [ '"1"', "Fri, 18 Dec 2026 00:00:00 GMT" ], site.requests.pop.headers.values_at("if-none-match", "if-modified-since")
  end

  test "a person who looks gets the whole list, whatever postie knows already" do
    site = start_endpoint { |request| request.headers["if-none-match"] ? [ 304, {}, [] ] : [ 200, {}, [ "[]" ] ] }

    assert_equal "[]", Watch::Request.new(watch(site.url, etag: '"1"'), conditional: false).answer.body
  end

  test "an answer that says nothing changed is no answer before the first" do
    assert_equal [ "The server says that nothing changed, but postie has not read it yet.", 304 ], unreadable { [ 304, {}, [] ] }
  end

  { "bearer" => [ { token: "t0ken" }, "authorization", "Bearer t0ken" ],
    "basic" => [ { user: "ada", password: "pa:ss" }, "authorization", "Basic YWRhOnBhOnNz" ],
    "header" => [ { header_name: "X-Api-Key", header_value: "k3y" }, "x-api-key", "k3y" ] }.each do |sign_in, (credentials, name, value)|
    test "it signs in with #{sign_in}, and a person never sees the secret" do
      site = start_endpoint
      watch = watch(site.url, sign_in:, **credentials)

      Watch::Request.new(watch).answer

      assert_equal value, site.requests.pop.headers[name]
      assert_includes Watch::Request.new(watch).to_s, "#{name}: #{value[/\A(Bearer|Basic) /]}••••••••"
    end
  end

  test "it follows a redirect, and what is relative in it" do
    site = start_endpoint { |request| request.path == "/old/feed" ? [ 301, { "location" => "../new" }, [] ] : [ 200, {}, [ "[]" ] ] }

    assert_equal "[]", answer_of("#{site.url}/old/feed", sign_in: "bearer", token: "t0ken").body
    assert_equal [ [ "/old/feed", "Bearer t0ken" ], [ "/new", "Bearer t0ken" ] ], Array.new(2) { site.requests.pop }.map { [ it.path, it.headers["authorization"] ] }
  end

  test "a credential does not go along to another place, and is not there again on the way back" do
    home = nil
    away = start_endpoint { [ 302, { "location" => "#{home.url}/back" }, [] ] }
    home = start_endpoint { |request| request.path == "/" ? [ 302, { "location" => away.url }, [] ] : [ 401, {}, [] ] }

    error = assert_raises(Watch::Unreadable) { answer_of(home.url, sign_in: "header", header_name: "x-api-key", header_value: "k3y") }

    assert_equal "The URL redirects to 127.0.0.1, and postie gives the credential to no other place. Watch the URL there.", error.message
    assert_equal [ "k3y", nil ], Array.new(2) { home.requests.pop.headers["x-api-key"] }
    assert_nil away.requests.pop.headers["x-api-key"]
  end

  %w[ localhost 2130706433 10.0.0.1 169.254.1.1 100.64.0.1 0.0.0.0 [::1] [::ffff:127.0.0.1] [::ffff:a9fe:101] [64:ff9b::a00:1] [fd00::1] [fe80::1] ].each do |inside|
    test "a redirect does not lead to #{inside}, inside the network" do
      message, = unreadable { [ 302, { "location" => "http://#{inside}:1/" }, [] ] }

      assert_equal "The URL redirects to #{inside.delete("[]")}, which is inside a private network. Watch that URL itself.", message
    end
  end

  { "169.254.169.254" => "169.254.169.254", "[::ffff:a9fe:a9fe]" => "::ffff:a9fe:a9fe, which is at ::ffff:169.254.169.254" }.each do |metadata, words|
    test "a redirect does not lead to #{metadata}, the metadata service of a cloud, and says so" do
      message, = unreadable { [ 302, { "location" => "http://#{metadata}/latest/meta-data/" }, [] ] }

      assert_equal "postie does not connect to #{words}. A cloud gives out the credentials of its servers there.", message
    end
  end

  test "a watched URL at the metadata service of a cloud is not read, nor one whose name leads there" do
    site = start_endpoint

    errors = metadata_service_at do
      [ site.url, site.url.sub("127.0.0.1", "localhost") ].map { |url| assert_raises(Watch::Unreadable) { answer_of(url) }.message }
    end

    assert_equal "postie does not connect to 127.0.0.1. A cloud gives out the credentials of its servers there.", errors.first
    assert_match(/\Apostie does not connect to localhost, which is at 127\.0\.0\.1\./, errors.last)
    assert_empty site.requests
  end

  # Whoever owns a name can let it mean another address a moment later.
  test "a redirect to the same host goes to the same address, whatever its name means by then" do
    site = start_endpoint { |request| request.path == "/" ? [ 302, { "location" => "/admin" }, [] ] : [ 200, {}, [ "[]" ] ] }

    looked_up = hosts_that_mean_this_one { assert_equal "[]", answer_of(site.url.sub("127.0.0.1", "feeds.example.com")).body }

    assert_equal [ "feeds.example.com", "127.0.0.1" ], looked_up
    assert_equal [ "/", "/admin" ], Array.new(2) { site.requests.pop.path }
  end

  test "a name that is too long for a host is the name of none" do
    host = "#{"a" * 2_000}.example.com"

    assert_equal "postie found no server with this name.", unreadable { [ 302, { "location" => "http://#{host}/" }, [] ] }.first
    assert_equal "postie found no server with this name.", assert_raises(Watch::Unreadable) { answer_of("http://#{host}/") }.message
  end

  test "a redirect leads only to a web address" do
    assert_equal [ "The URL redirects to something that is not a web address.", 302 ], unreadable { [ 302, { "location" => "file:///etc/passwd" }, [] ] }
    assert_equal [ "The URL redirects to something that is not a web address.", 302 ], unreadable { [ 302, { "location" => "http://" }, [] ] }
  end

  test "redirects do not go round and round" do
    asked = 0

    assert_equal [ "The URL redirects more than 5 times.", 302 ], unreadable { asked += 1; [ 302, { "location" => "/" }, [] ] }
    assert_equal 6, asked
  end

  test "a redirect does not lead from https to http" do
    with_https_server("HTTP/1.1 302 Found\r\nlocation: http://localhost:1/\r\ncontent-length: 0\r\n\r\n") do |url, certificate|
      assert_equal "postie could not open a secure connection to the server: certificate verify failed (self-signed certificate).", assert_raises(Watch::Unreadable) { answer_of(url) }.message

      OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE.add_cert(certificate)
      assert_equal "The URL redirects from https to http, where anyone on the way could change the answer.", assert_raises(Watch::Unreadable) { answer_of(url) }.message
    end
  end

  { 401 => "The server wants a credential. Add one under Sign in.", 404 => "Nothing is at this URL. It moved or is gone.", 429 => "The server says that postie asks too often.",
    500 => "The server has a problem of its own.", 204 => "postie can read only an answer of 200.", 300 => "postie can read only an answer of 200." }.each do |status, words|
    test "an answer of #{status} is unreadable, in words without its body" do
      assert_equal [ words, status ], unreadable { [ status, {}, status == 204 ? [] : [ "s3cret" ] ] }
    end
  end

  test "a credential that is refused" do
    site = start_endpoint { [ 403, {}, [] ] }

    assert_equal "The server refused the credential.", assert_raises(Watch::Unreadable) { answer_of(site.url, sign_in: "bearer", token: "old") }.message
  end

  test "it waits as long as it is asked to, up to a day" do
    freeze_time do
      { "120" => 120, "Sat, 01 Jan 2000 00:00:00 GMT" => 0, 2.hours.from_now.httpdate => 7_200, "999999999" => 86_400, "soon" => nil }.each do |header, seconds|
        site = start_endpoint { [ 503, { "retry-after" => header }, [] ] }
        wait = assert_raises(Watch::Unreadable) { answer_of(site.url) }.retry_after

        seconds ? assert_in_delta(seconds, wait, 1) : assert_nil(wait)
      end
    end
  end

  test "an answer over the size limit is refused, also when it is small until it is unpacked" do
    packed = ActiveSupport::Gzip.compress(" " * 6.megabytes)

    [ [ {}, " " * 6.megabytes ], [ { "content-encoding" => "gzip" }, packed ] ].each do |headers, body|
      assert_equal [ "The answer is larger than 5 MiB. Watch a URL that lists less.", 200 ], unreadable { [ 200, headers, [ body ] ] }
    end
  end

  test "an answer that breaks off is not taken for a whole one" do
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new { server.accept.then { |socket| socket.readpartial(4096) && socket.write("HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\n[]") && socket.close } }

    assert_equal "The answer broke off, or is not HTTP.", assert_raises(Watch::Unreadable) { answer_of("http://127.0.0.1:#{server.addr[1]}") }.message
  ensure
    thread.join
    server.close
  end

  test "a header that is too long is said in words" do
    site = start_endpoint { [ 200, { "x-trace" => "a" * 70_000 }, [ "[]" ] ] }

    assert_equal "The answer has a header that is too long, or that HTTP does not allow.", assert_raises(Watch::Unreadable) { answer_of(site.url) }.message
  end

  test "it asks once, also when nobody answers" do
    server = TCPServer.new("127.0.0.1", 0)
    asked = 0
    thread = Thread.new do
      loop do
        socket = server.accept
        socket.readpartial(4096)
        asked += 1
        socket.close
      end
    rescue IOError
      nil
    end

    assert_equal "The answer broke off, or is not HTTP.", assert_raises(Watch::Unreadable) { answer_of("http://127.0.0.1:#{server.addr[1]}") }.message
    assert_equal 1, asked
  ensure
    server.close
    thread.join
  end

  test "an answer that comes drop by drop does not hold postie up" do
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      socket = server.accept
      socket.write("HTTP/1.1 200 OK\r\n\r\n")
      loop { socket.write(" ") && sleep(0.05) }
    rescue SystemCallError
      nil
    end

    with_time_limit(0.5) do
      assert_equal "The server did not answer in time.", assert_raises(Watch::Unreadable) { answer_of("http://127.0.0.1:#{server.addr[1]}") }.message
    end
  ensure
    thread.join
    server.close
  end

  test "nobody is there" do
    closed = TCPServer.new("127.0.0.1", 0).then { |server| server.addr[1].tap { server.close } }

    assert_equal "postie could not connect to the server.", assert_raises(Watch::Unreadable) { answer_of("http://127.0.0.1:#{closed}") }.message
    assert_equal "postie found no server with this name.", assert_raises(Watch::Unreadable) { answer_of("http://nobody.invalid") }.message
  end

  private
    def watch(url, **attributes)
      Watch.for_new_source(name: "Releases", url:, **attributes)
    end

    def answer_of(url, **attributes)
      Watch::Request.new(watch(url, **attributes)).answer
    end

    def with_https_server(answer)
      key = OpenSSL::PKey::EC.generate("prime256v1")
      certificate = OpenSSL::X509::Certificate.new
      certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse("/CN=localhost")
      certificate.not_before, certificate.not_after = 1.hour.ago, 1.hour.from_now
      certificate.public_key = key
      certificate.add_extension OpenSSL::X509::ExtensionFactory.new.create_extension("subjectAltName", "DNS:localhost")
      certificate.sign(key, "SHA256")
      context = OpenSSL::SSL::SSLContext.new.tap { it.add_certificate(certificate, key) }
      server = OpenSSL::SSL::SSLServer.new(TCPServer.new("localhost", 0), context)
      thread = Thread.new do
        loop do
          server.accept.then { |socket| socket.readpartial(4096) && socket.write(answer) && socket.close }
        rescue OpenSSL::SSL::SSLError
          next # The other side did not trust the certificate.
        end
      rescue IOError
        nil
      end

      yield "https://localhost:#{server.to_io.addr[1]}", certificate
    ensure
      server.close
      thread.join
    end

    # Every host leads to 127.0.0.1 in the block. Returns the hosts that were looked up.
    def hosts_that_mean_this_one
      hosts = []
      look_up = Addrinfo.method(:getaddrinfo)
      Addrinfo.define_singleton_method(:getaddrinfo) { |host, *rest, **options| look_up.call((hosts << host) && "127.0.0.1", *rest, **options) }
      yield
      hosts
    ensure
      Addrinfo.define_singleton_method(:getaddrinfo, look_up)
    end

    # The words and the status.
    def unreadable(&answer)
      site = start_endpoint(&answer)
      error = assert_raises(Watch::Unreadable) { answer_of(site.url) }

      [ error.message, error.status ]
    end

    def with_time_limit(seconds)
      limit = Watch::Request::TIME_LIMIT
      Watch::Request.send(:remove_const, :TIME_LIMIT)
      Watch::Request.const_set(:TIME_LIMIT, seconds)
      yield
    ensure
      Watch::Request.send(:remove_const, :TIME_LIMIT)
      Watch::Request.const_set(:TIME_LIMIT, limit)
    end
end
