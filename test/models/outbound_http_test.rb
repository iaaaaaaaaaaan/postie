require "test_helper"
require "test_helpers/endpoint_test_helper"

class OutboundHttpTest < ActiveSupport::TestCase
  include EndpointTestHelper

  test "when an address of a name does not answer, postie tries the next one" do
    site = start_endpoint
    port = URI(site.url).port

    body = with_addresses("hooks.example.com" => [ "::1", "127.0.0.1" ]) { OutboundHttp.start("hooks.example.com", port) { it.get("/").body } }

    assert_equal "ok", body
    assert_equal "/", site.requests.pop(true).path
  end

  # The services where a cloud gives a server its credentials, and other ways to write their addresses.
  %w[
    169.254.169.254 2852039166 0251.0376.0251.0376 0xa9fea9fe 0xa9.0xfe.0xa9.0xfe 169.254.43518 ::ffff:169.254.169.254 ::ffff:a9fe:a9fe
    fd00:ec2::254 fd00:ec2:0:0:0:0:0:254 169.254.170.2 169.254.170.23 fd00:ec2::23 fd20:ce::254 168.63.129.16 100.100.100.200
    fd00:a9fe:a9fe::1 fd00:c1::a9fe:a9fe 169.254.0.23
  ].each do |address|
    test "postie does not connect to #{address}" do
      assert_raises(OutboundHttp::Refused) { OutboundHttp.addresses_of(address) }
    end
  end

  %w[ 127.0.0.1 ::1 10.0.0.1 172.16.0.1 192.168.1.1 100.64.0.1 fd00::1 ].each do |address|
    test "postie connects to #{address}, which can be a service next to it" do
      assert_equal [ IPAddr.new(address).to_s ], OutboundHttp.addresses_of(address)
    end
  end

  test "a refusal says where a name leads" do
    error = with_addresses("hooks.example.com" => [ "203.0.113.7", "169.254.169.254" ]) do
      assert_raises(OutboundHttp::Refused) { OutboundHttp.addresses_of("hooks.example.com") }
    end

    assert_equal "postie does not connect to hooks.example.com, which is at 169.254.169.254. A cloud gives out the credentials of its servers there.", error.message
  end

  test "a connection is refused before it opens" do
    site = start_endpoint

    metadata_service_at do
      assert_raises(OutboundHttp::Refused) { OutboundHttp.start("127.0.0.1", URI(site.url).port) { it.get("/") } }
    end

    assert_empty site.requests
  end

  private
    # In the block, each name in the table has the addresses that it gives, and no other.
    def with_addresses(table)
      look_up = Addrinfo.method(:getaddrinfo)
      Addrinfo.define_singleton_method(:getaddrinfo) { |host, *rest, **options| table[host]&.map { Addrinfo.tcp(it, 0) } || look_up.call(host, *rest, **options) }
      yield
    ensure
      Addrinfo.define_singleton_method(:getaddrinfo, look_up)
    end
end
