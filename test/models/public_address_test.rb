require "test_helper"

class PublicAddressTest < ActiveSupport::TestCase
  %w[
    0.0.0.0 10.1.2.3 100.64.0.1 127.0.0.1 127.8.8.8 169.254.169.254 172.16.0.1 172.31.255.255 192.0.0.8 192.0.2.1 192.168.1.1 198.18.0.1
    198.51.100.1 203.0.113.7 224.0.0.1 240.0.0.1 255.255.255.255
    :: ::1 ::ffff:10.0.0.1 ::ffff:8.8.8.8 64:ff9b::a00:1 64:ff9b:1::1 100::1 2001::1 2001:db8::1 2002:a00:1:: 3fff::1 5f00::1 fc00::1 fd12::1 fe80::1 ff02::1
  ].each do |address|
    test "#{address} is not public" do
      assert_not PublicAddress.public?(address)
    end
  end

  %w[ 1.1.1.1 8.8.8.8 100.63.255.255 172.32.0.1 192.0.1.1 2606:4700:4700::1111 2a00:1450:4001::1 ].each do |address|
    test "#{address} is public" do
      assert PublicAddress.public?(address)
    end
  end

  # As a lookup reads them, whatever they look like.
  %w[ 127.0.0.1 127.1 0x7f.0.0.1 2130706433 localhost ::1 ].each do |host|
    test "the host #{host} leads to this machine, which is not public" do
      error = assert_raises(PublicAddress::Missing) { PublicAddress.of(host, 443) }

      assert_equal "#{host} has no public address, and postie sends the events of an agent to no other.", error.message
    end
  end

  test "a host with a private and a public address is reached at the public one" do
    answer = %w[ 10.0.0.5 93.184.216.34 ].map { Addrinfo.tcp(it, 443) }

    resolving_to(answer) { assert_equal "93.184.216.34", PublicAddress.of("agent.example.com", 443) }
  end

  private
    def resolving_to(answer)
      lookup = Addrinfo.method(:getaddrinfo)
      Addrinfo.define_singleton_method(:getaddrinfo) { |*, **| answer }
      yield
    ensure
      Addrinfo.define_singleton_method(:getaddrinfo, lookup)
    end
end
