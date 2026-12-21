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
