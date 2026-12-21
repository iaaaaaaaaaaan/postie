require "net/http"

# Net::HTTP for each request to a URL that a person gave postie. It connects to no metadata service of a cloud, which gives
# the credentials of the server to whatever asks from inside. A private or loopback address stays open, because people run
# postie next to their own services.
class OutboundHttp < Net::HTTP
  class Refused < StandardError; end

  # 169.254.169.254 at nearly every cloud, and the addresses of each cloud besides:
  # AWS https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instancedata-data-retrieval.html,
  #   https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task-iam-roles.html and
  #   https://docs.aws.amazon.com/eks/latest/userguide/pod-id-agent-config-ipv6.html
  # Google Cloud https://cloud.google.com/compute/docs/metadata/querying-metadata
  # Azure https://learn.microsoft.com/azure/virtual-network/what-is-ip-address-168-63-129-16
  # Alibaba Cloud https://www.alibabacloud.com/help/en/ecs/user-guide/view-instance-metadata
  # Akamai https://techdocs.akamai.com/cloud-computing/docs/metadata-service-api
  # Oracle Cloud https://github.com/canonical/cloud-init/blob/main/cloudinit/sources/DataSourceOracle.py
  # Tencent Cloud https://cloud.tencent.com/developer/article/2205750
  METADATA = %w[
    169.254.169.254
    fd00:ec2::254 169.254.170.2 169.254.170.23 fd00:ec2::23
    fd20:ce::254
    168.63.129.16
    100.100.100.200
    fd00:a9fe:a9fe::1
    fd00:c1::a9fe:a9fe
    169.254.0.23
  ].map { IPAddr.new(it) }

  # The addresses of a host, in the order to try them. A URL can write an address in many ways, such as 2852039166 or
  # [::ffff:a9fe:a9fe], and the lookup writes each in one way. Raises Refused when one is a metadata service.
  def self.addresses_of(host)
    addresses = Addrinfo.getaddrinfo(host, nil, nil, :STREAM).map(&:ip_address).uniq

    if metadata = addresses.find { METADATA.include?(IPAddr.new(it).native) }
      raise Refused, "postie does not connect to #{host}#{", which is at #{metadata}" if host != metadata}. A cloud gives out the credentials of its servers there."
    end
    addresses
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
