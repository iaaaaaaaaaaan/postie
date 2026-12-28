require "net/http"

# Net::HTTP for each request to a URL that a person gave postie. It sends no request to the metadata service of a cloud,
# which gives the credentials of a server to whatever asks from inside. A private or loopback address stays open, because
# people run postie next to their own services.
class OutboundHttp < Net::HTTP
  # Net::HTTP puts "Failed to open TCP connection" before the words of an error that comes while it connects. A refusal
  # keeps its own words.
  class Refused < StandardError
    def exception(*) = self
  end

  # There was no connection to the server, so it got nothing of the request.
  class NotConnected < StandardError; end

  NO_ANSWER = [
    NotConnected,
    Timeout::Error,
    SystemCallError,
    IOError,
    OpenSSL::SSL::SSLError,
    Net::ProtocolError,
    Net::HTTPBadResponse,
    Net::HTTPHeaderSyntaxError,
    Zlib::Error
  ]

  # OpenSSL says these in the middle of its own state, such as "SSL_connect returned=1 errno=0 state=error: …".
  BAD_CERTIFICATE = /certificate verify failed \((?<reason>.+)\)/
  CERTIFICATE_OF_ANOTHER = /does not match the server certificate/
  NO_TLS = /wrong version number|record layer failure|packet length too long/

  # 169.254.169.254 at nearly every cloud, and the addresses of each cloud besides:
  # AWS https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instancedata-data-retrieval.html,
  #   https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task-iam-roles.html and
  #   https://docs.aws.amazon.com/eks/latest/userguide/pod-id-agent-config-ipv6.html
  # Google Cloud https://cloud.google.com/compute/docs/metadata/querying-metadata and, for GKE,
  #   https://cloud.google.com/kubernetes-engine/docs/concepts/workload-identity
  # Azure https://learn.microsoft.com/azure/virtual-network/what-is-ip-address-168-63-129-16
  # Alibaba Cloud https://www.alibabacloud.com/help/en/ecs/user-guide/view-instance-metadata
  # Akamai https://techdocs.akamai.com/cloud-computing/docs/metadata-service-api
  # Oracle Cloud https://github.com/canonical/cloud-init/blob/main/cloudinit/sources/DataSourceOracle.py
  # Tencent Cloud https://cloud.tencent.com/developer/article/2205750
  # Scaleway https://www.scaleway.com/en/docs/instances/how-to/use-cloud-init/
  # OpenStack https://docs.openstack.org/nova/latest/user/metadata.html
  METADATA = %w[
    169.254.169.254
    fd00:ec2::254 169.254.170.2 169.254.170.23 fd00:ec2::23
    fd20:ce::254 169.254.169.252
    168.63.129.16
    100.100.100.200
    fd00:a9fe:a9fe::1
    fd00:c1::a9fe:a9fe
    169.254.0.23
    169.254.42.42 fd00:42::42
    fe80::a9fe:a9fe
  ].map { IPAddr.new(it) }

  # Where an IPv6 network reaches an IPv4 address through NAT64: https://www.rfc-editor.org/rfc/rfc6052
  NAT64 = IPAddr.new("64:ff9b::/96")

  # The metadata service at a host that is an address, or nil. An address can be written in many ways, such as 2852039166
  # or [::ffff:a9fe:a9fe], and this reads it as the system reads it to connect. A name is not looked up.
  def self.metadata_at(host)
    written = Addrinfo.getaddrinfo(host.delete_prefix("[").delete_suffix("]").delete_suffix("."), nil, nil, :STREAM, nil, Socket::AI_NUMERICHOST).first.ip_address
    address = IPAddr.new(written.sub(/%.*/, "")).native
    address = IPAddr.new(address.to_i & 0xffff_ffff, Socket::AF_INET) if NAT64.include?(address)
    address if METADATA.include?(address)
  rescue SocketError
    nil
  end

  private
    # A host that is the address of a metadata service gets no connection. This holds behind a proxy too, which would get the
    # address as it is.
    def connect
      metadata = self.class.metadata_at(address)
      raise Refused, refusal(metadata) if metadata

      super
    rescue Refused, Net::HTTPClientException # a proxy refuses with that one
      raise
    rescue Timeout::Error
      raise NotConnected, "There was no connection in time."
    rescue OpenSSL::SSL::SSLError => error
      raise NotConnected, why_not_secure(error.message)
    rescue => error
      raise NotConnected, error.message
    end

    def why_not_secure(message)
      case message
      when BAD_CERTIFICATE
        "postie does not trust its certificate (#{message[BAD_CERTIFICATE, :reason]}). Repair it there."
      when CERTIFICATE_OF_ANOTHER
        "postie does not trust its certificate (hostname mismatch). Repair it there."
      when NO_TLS
        "It does not use TLS, though the URL starts with https://. Repair it there or in postie."
      else
        message
      end
    end

    # Net::HTTP connects here by name, and Ruby tries the addresses of the name as it always does. postie looks at the
    # address that answered before TLS or a request sends a byte. Behind a proxy, this is the connection to the proxy,
    # which looks the name up itself, so the proxy has to refuse a name that leads to a metadata service.
    def timeouted_connect(...)
      socket = super
      metadata = self.class.metadata_at(socket.remote_address.ip_address) unless proxy?
      raise Refused, refusal(metadata) if metadata

      socket
    rescue
      socket&.close
      raise
    end

    def refusal(metadata)
      "postie sends no request to #{address}#{", which is at #{metadata}" unless address == metadata.to_s}, the metadata service of a cloud."
    end
end
