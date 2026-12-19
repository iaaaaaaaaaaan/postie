# Looks up a host that a program named, not a person, so that nobody reaches through postie what only its own network
# reaches. The caller connects to the address that comes back. The name could lead somewhere else a moment later.
module PublicAddress
  class Missing < SocketError; end

  LOOKUP_TIME = 5 # seconds

  # https://www.iana.org/assignments/iana-ipv4-special-registry, and multicast
  NOT_PUBLIC = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24
    192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
  ].map { IPAddr.new(it) }

  # https://www.iana.org/assignments/iana-ipv6-special-registry. Public addresses are all in one block, and what can
  # lead to an IPv4 address in it is left out: 6to4 and Teredo.
  PUBLIC_6 = IPAddr.new("2000::/3")
  NOT_PUBLIC_6 = %w[ 2001::/23 2001:db8::/32 2002::/16 3fff::/20 ].map { IPAddr.new(it) }

  extend self

  def of(host, port)
    addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, timeout: LOOKUP_TIME).map(&:ip_address)

    addresses.find { public?(it) } || raise(Missing, "#{host} has no public address, and postie sends the events of an agent to no other.")
  end

  def public?(address)
    ip = IPAddr.new(address)

    ip.ipv4? ? NOT_PUBLIC.none? { it.include?(ip) } : PUBLIC_6.include?(ip) && NOT_PUBLIC_6.none? { it.include?(ip) }
  rescue IPAddr::Error
    false
  end
end
