require "net/http"

# Net::HTTP for each request to a URL that a person gave postie.
class OutboundHttp < Net::HTTP
  # The addresses of a host, in the order to try them.
  def self.addresses_of(host)
    Addrinfo.getaddrinfo(host, nil, nil, :STREAM).map(&:ip_address).uniq
  end

  private
    # postie looks the name up itself and connects to an address that it looked at, so that the name cannot mean another
    # address by the time of the connection. When an address does not answer, the next one may, as Net::HTTP would try it.
    def connect
      addresses = begin
        self.class.addresses_of(@ipaddr || address)
      rescue SocketError => error
        raise error, "Failed to open TCP connection to #{address}:#{port} (#{error.message})"
      end

      addresses.each_with_index do |checked, index|
        @ipaddr = checked
        return super()
      rescue SystemCallError, Net::OpenTimeout
        raise if index == addresses.size - 1
      end
    end
end
