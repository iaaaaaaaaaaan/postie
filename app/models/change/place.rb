# Where an address leads, as far as everybody can look it up: the domain that somebody registered, or an IP address.
# Services put a key in any other part of it, also in front of the domain and before the @, and nothing tells that key from
# a name. So two addresses that differ only there are one place, and a host that nobody registered is none.
module Change::Place
  def self.of(address)
    host = address.include?("://") ? URI(address).hostname : address.rpartition("@").last

    IPAddr.new(host).to_s
  rescue IPAddr::Error
    # The list also has the hosts of services that give each customer a name under theirs. That name can be the key.
    PublicSuffix.domain(host, default_rule: nil, ignore_private: true)
  rescue URI::Error
    nil
  end
end
