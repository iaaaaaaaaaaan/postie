require "test_helper"
require "test_helpers/raw_server"

# What becomes of a message when the connection breaks, and whether it can have arrived.
class Destination::OverHttpTest < ActiveSupport::TestCase
  OK = "HTTP/1.1 200 OK\r\n"

  teardown { @server&.stop }

  test "a server that hangs up before the connection is secure got nothing, and gets the message again" do
    serve { |client| client.readpartial(16.kilobytes) }

    assert_not_sent Destination::Retry, /\AThe request to the endpoint failed\. .*unexpected eof/, deliver_to("https")
  end

  test "a server that never agrees on a secure connection got nothing, and gets the message again" do
    serve { sleep }

    stub_const(Destination::OverHttp, :TIMEOUTS, { open_timeout: 0.1, read_timeout: 5 }) do
      no_connection = "The request to the endpoint failed. There was no connection in time."
      assert_not_sent Destination::Retry, no_connection, deliver_to("https")
    end
  end

  { "IP:127.0.0.1" => "self-signed certificate", "IP:10.0.0.1" => "hostname mismatch" }.each do |name, reason|
    test "a server whose certificate is not valid, with a #{reason}, got nothing, and the error says what to repair" do
      serve_tls(name) { |client| read_request(client) }
      outcome = reason == "hostname mismatch" ? trusting_the_server { deliver_to("https") } : deliver_to("https")

      error = "The request to the endpoint failed. Its certificate is not valid (#{reason}). Repair it there."
      assert_not_sent Destination::Retry, error, outcome
    end
  end

  test "a server without TLS got nothing, and the error says what to repair" do
    serve { |client| client.readpartial(16.kilobytes) && client.write("HTTP/1.1 400 Bad Request\r\n\r\n") }

    error = "The request to the endpoint failed. It does not use TLS, though the URL starts with https://. " \
      "Repair it there or in postie."
    assert_not_sent Destination::Retry, error, deliver_to("https")
  end

  {
    "502 Bad Gateway" => Destination::Retry,
    "403 Forbidden" => Destination::Rejected
  }.each do |answer, outcome|
    test "a message for which a proxy makes no connection, with #{answer}, went nowhere and is #{outcome}" do
      serve { |client| client.gets("\r\n\r\n") && client.write("HTTP/1.1 #{answer}\r\n\r\n") }

      through_proxy do
        assert_not_sent outcome, /#{answer.to_i}/, deliver_to("https", "hooks.example.invalid")
      end
    end
  end

  test "a message whose proxy hangs up before it has a connection goes again" do
    serve { |client| client.gets("\r\n\r\n") }

    through_proxy do
      assert_not_sent Destination::Retry, /end of file/, deliver_to("https", "hooks.example.invalid")
    end
  end

  %w[ http https ].each do |scheme|
    test "a server that dies after it has the request, over #{scheme}, may have the message, and gets it again" do
      take_and_die = ->(client) { read_request(client) }
      scheme == "https" ? serve_tls(&take_and_die) : serve(&take_and_die)

      outcome = trusting_the_server { deliver_to(scheme) }
      assert_instance_of Destination::Retry, outcome
      assert_predicate outcome.exchange, :answer_lost
    end
  end

  test "the status counts when a secure server hangs up without a word at the end of its answer" do
    serve_tls { |client| read_request(client) && client.write("#{OK}\r\nthanks") }
    assert_delivered "thanks", trusting_the_server { deliver_to("https") }
  end

  test "the status counts when the rest of the answer never comes" do
    serve { |client| read_request(client) && client.write("#{OK}content-length: 10\r\n\r\nhalf") && sleep }

    stub_const(Destination::OverHttp, :TIMEOUTS, { open_timeout: 5, read_timeout: 0.3 }) do
      assert_delivered "half", deliver_to("http")
    end
  end

  test "the status counts when the connection is reset in the rest of the answer" do
    serve do |client|
      read_request(client)
      client.write "#{OK}content-length: 10\r\n\r\nhalf"
      client.setsockopt(:SOCKET, :LINGER, [ 1, 0 ].pack("ii"))
    end

    assert_delivered(/\A(half)?\z/, deliver_to("http"))
  end

  test "the status counts when the answer breaks off in a chunk" do
    serve { |client| read_request(client) && client.write("#{OK}transfer-encoding: chunked\r\n\r\nff\r\nhalf") }

    assert_delivered "half", deliver_to("http")
  end

  private
    def serve(&)
      @server = RawServer.new(&)
    end

    # Its connections end as those of a server that dies, without the goodbye of TLS.
    def serve_tls(name = "IP:127.0.0.1")
      @key = OpenSSL::PKey::EC.generate("prime256v1")
      @certificate = certificate_for(@key, name)
      context = OpenSSL::SSL::SSLContext.new.tap { it.add_certificate(@certificate, @key) }

      serve do |client|
        secure = OpenSSL::SSL::SSLSocket.new(client, context)
        yield secure.accept
      rescue OpenSSL::SSL::SSLError
        nil # postie left.
      end
    end

    def certificate_for(key, name)
      OpenSSL::X509::Certificate.new.tap do |certificate|
        certificate.version = 2
        certificate.serial = 1
        certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse("/CN=localhost")
        certificate.not_before = 1.day.ago
        certificate.not_after = 1.day.from_now
        certificate.public_key = key
        certificate.add_extension OpenSSL::X509::ExtensionFactory.new.create_extension("subjectAltName", name)
        certificate.sign key, "SHA256"
      end
    end

    def trusting_the_server(&)
      store = OpenSSL::X509::Store.new
      store.add_cert(@certificate) if @certificate
      stub_const(OpenSSL::SSL::SSLContext, :DEFAULT_CERT_STORE, store, &)
    end

    def through_proxy
      ENV["http_proxy"] = @server.url
      yield
    ensure
      ENV.delete("http_proxy")
    end

    def read_request(client)
      head = client.gets("\r\n\r\n")
      client.read(head[/^content-length: *(\d+)/i, 1].to_i)
    end

    def deliver_to(scheme, host = "127.0.0.1")
      endpoint = Destination::Http.create!(name: "billing", url: "#{scheme}://#{host}:#{@server.port}/hooks")
      endpoint.deliver(Destination::Message.new(id: "postie-7", payload: { "body" => "a" }, event: events(:push)))
    end

    def assert_not_sent(kind, error, outcome)
      assert_instance_of kind, outcome
      error.is_a?(Regexp) ? assert_match(error, outcome.exchange.error) : assert_equal(error, outcome.exchange.error)
      assert_not outcome.exchange.answer_lost
    end

    def assert_delivered(body, outcome)
      assert_instance_of Destination::Delivered, outcome
      assert_equal [ 200, nil ], [ outcome.exchange.response_code, outcome.exchange.error ]
      assert_match body, outcome.exchange.response_body
    end
end
