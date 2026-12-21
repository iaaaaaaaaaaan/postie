require "test_helper"
require "test_helpers/raw_server"

class OutboundHttpTest < ActiveSupport::TestCase
  # The services where a cloud gives a server its credentials and data, and other ways to write their addresses.
  %w[
    169.254.169.254 2852039166 0251.0376.0251.0376 0xa9fea9fe 0xa9.0xfe.0xa9.0xfe 169.254.43518 169.16689662 169.254.169.254.
    [::ffff:169.254.169.254] [::ffff:a9fe:a9fe] [0:0:0:0:0:ffff:a9fe:a9fe] [::a9fe:a9fe] [64:ff9b::a9fe:a9fe] [64:ff9b::168.63.129.16]
    fd00:ec2::254 [FD00:EC2:0:0:0:0:0:254] 169.254.170.2 169.254.170.23 fd00:ec2::23 fd20:ce::254 169.254.169.252 168.63.129.16
    100.100.100.200 fd00:a9fe:a9fe::1 fd00:c1::a9fe:a9fe 169.254.0.23 169.254.42.42 fd00:42::42 fe80::a9fe:a9fe
  ].each do |host|
    test "postie refuses #{host} before it connects" do
      assert_equal :refused, attempt(host)
    end
  end

  %w[ 127.0.0.1 ::1 10.0.0.1 172.16.0.1 192.168.1.1 100.64.0.1 fd00::1 169.254.169.253 169.254.1.1 168.63.129.17 64:ff9b::a00:1 ].each do |address|
    test "postie connects to #{address}, which can be a service next to it" do
      assert_equal address, attempt(address)
    end
  end

  test "a name that leads to a metadata service gets a connection, and not a byte" do
    metadata_service do |service|
      [ false, true ].each do |tls|
        error = assert_raises(OutboundHttp::Refused) { OutboundHttp.start("localhost", service.port, use_ssl: tls) { it.get("/latest/meta-data/") } }

        assert_equal "postie sends no request to localhost, which is at 127.0.0.1, the metadata service of a cloud.", error.message
        assert_equal "", service.connection
      end
    end
  end

  # Whoever owns a name can let it mean another address on the next connection.
  test "each connection is looked at, also when Net::HTTP connects again" do
    metadata_service do |service|
      http = OutboundHttp.new("localhost", service.port)
      first = stub_const(OutboundHttp, :METADATA, []) { http.start.get("/latest/meta-data/").body }

      assert_raises(OutboundHttp::Refused) { http.get("/latest/meta-data/iam/security-credentials/") }
      assert_equal FakeMetadataService::CREDENTIALS, first
      assert_equal [ "GET /latest/meta-data/ HTTP/1.1", "" ], Array.new(2) { service.connection.lines.first.to_s.chomp }
    end
  end

  test "an address that postie chose for a name is looked at before it connects" do
    http = OutboundHttp.new("feeds.example.com", 80)
    http.ipaddr = "169.254.169.254"

    error = assert_raises(OutboundHttp::Refused) { without_connections { http.start } }
    assert_equal "postie sends no request to feeds.example.com, which is at 169.254.169.254, the metadata service of a cloud.", error.message
  end

  test "behind a proxy, postie asks the proxy for the name, and looks nothing up itself" do
    asked = Queue.new
    proxy = RawServer.new { |client| asked << client.gets("\r\n\r\n") && client.write("HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n") }

    assert_raises(Net::HTTPClientException) { OutboundHttp.start("hooks.example.invalid", 443, "127.0.0.1", proxy.port, use_ssl: true) }
    assert_equal "CONNECT hooks.example.invalid:443 HTTP/1.1\r\nHost: hooks.example.invalid:443\r\n\r\n", asked.pop
  ensure
    proxy&.stop
  end

  test "behind a proxy, postie refuses an address of a metadata service before it connects to the proxy" do
    proxy = RawServer.new { |client| client.gets("\r\n\r\n") && client.write("HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\n{}") }

    [ "169.254.169.254", "0xa9fea9fe", "[::ffff:a9fe:a9fe]" ].each do |host|
      assert_raises(OutboundHttp::Refused) { OutboundHttp.start(host, 80, "127.0.0.1", proxy.port) { it.get("/latest/meta-data/") } }
    end
    assert_empty proxy.clients
  ensure
    proxy&.stop
  end

  private
    # What postie does with a host when no connection can open: :refused, or the address that it was about to connect to.
    # No test reaches a real metadata service, nor any other host.
    def attempt(host)
      without_connections { catch(:connecting) { OutboundHttp.start(host, 80) } }
    rescue OutboundHttp::Refused
      :refused
    end

    def without_connections
      TCPSocket.define_singleton_method(:open) { |address, *| throw :connecting, address }
      yield
    ensure
      TCPSocket.singleton_class.remove_method(:open)
    end
end
