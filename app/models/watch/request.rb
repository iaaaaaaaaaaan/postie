require "net/http"

# One request for a watched URL. Whoever answers is a stranger, so the answer has a limit of time, size and redirects, and no
# redirect gets the credential out of its place, or postie into the network that it runs in.
class Watch::Request
  Answer = Data.define(:status, :body, :etag, :last_modified) do
    def unchanged?
      status == 304
    end
  end

  ACCEPT = "application/json, application/atom+xml, application/rss+xml, application/xml;q=0.9, */*;q=0.5"
  MASK = "••••••••"
  NO_SERVER = "postie found no server with this name."

  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }
  TIME_LIMIT = 20.seconds # for all redirects together
  SIZE_LIMIT = 5.megabytes
  REDIRECTS = %w[ 301 302 303 307 308 ]
  MOST_REDIRECTS = 5
  LONGEST_HOST = 253 # characters of a name, as DNS has it
  LONGEST_WAIT = 1.day

  # Every address that is not of the public internet: https://www.iana.org/assignments/iana-ipv4-special-registry and
  # https://www.iana.org/assignments/iana-ipv6-special-registry
  INSIDE = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.168.0.0/16 198.18.0.0/15 224.0.0.0/3
    ::/96 64:ff9b::/96 64:ff9b:1::/48 2001::/23 2002::/16 fc00::/7 fe80::/10 ff00::/8
  ].map { IPAddr.new(it) }

  # Conditional, it asks only for what changed since the last answer that postie read.
  def initialize(watch, conditional: true)
    @watch = watch
    @conditional = conditional
  end

  # Raises Watch::Unreadable without a document, or a 304.
  def answer
    response, body = Timeout.timeout(TIME_LIMIT) { follow URI(@watch.url) }

    case response
    when Net::HTTPOK then Answer.new(200, body, version(response["etag"]), version(response["last-modified"]))
    when Net::HTTPNotModified
      raise unreadable("The server says that nothing changed, but postie has not read it yet.", response) unless headers.key?("if-none-match") || headers.key?("if-modified-since")
      Answer.new(304, nil, nil, nil)
    else raise unreadable(explain(response), response)
    end
  rescue OutboundHttp::Refused => error
    raise unreadable(error.message)
  rescue Timeout::Error
    raise unreadable("The server did not answer in time.")
  rescue OpenSSL::SSL::SSLError => error
    raise unreadable([ "postie could not open a secure connection to the server", error.message[/certificate verify failed \(.+\)/] ].compact.join(": ").concat("."))
  rescue SocketError
    raise unreadable(NO_SERVER)
  rescue SystemCallError
    raise unreadable("postie could not connect to the server.")
  rescue IOError, Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Zlib::Error
    raise unreadable("The answer broke off, or is not HTTP.")
  rescue ArgumentError => error # Net::HTTP says in this way what is wrong with a header.
    raise unless error.message.include?("header")
    raise unreadable("The answer has a header that is too long, or that HTTP does not allow.")
  end

  # The request as a person may see it.
  def to_s
    sign_in = @watch.sign_in_headers.transform_values { |value| "#{value[/\A(Bearer|Basic) /]}#{MASK}" }

    [ "GET #{@watch.url}", *headers.merge(sign_in).map { |name, value| "#{name}: #{value}" } ].join("\n")
  end

  private
    def follow(uri, redirects: 0)
      response, body = get(uri)
      return [ response, body ] unless response.code.in?(REDIRECTS) && response["location"]

      raise unreadable("The URL redirects more than #{MOST_REDIRECTS} times.", response) if redirects == MOST_REDIRECTS

      follow redirect(uri, response), redirects: redirects + 1
    end

    # Where a redirect leads. The credential stays behind for good when that is another origin.
    def redirect(uri, response)
      target = URI.join(uri, response["location"])
      raise unreadable("The URL redirects to something that is not a web address.", response) unless target.is_a?(URI::HTTP) && target.hostname.present?
      raise unreadable("The URL redirects from https to http, where anyone on the way could change the answer.", response) if uri.scheme == "https" && target.scheme == "http"

      @left ||= target.hostname if SavedSecrets.place_of(target) != SavedSecrets.place_of(uri)
      target
    rescue URI::Error
      raise unreadable("The URL redirects to something that is not a web address.", response)
    end

    # Without max_retries, Net::HTTP would ask a second time on its own. With ignore_eof, half an answer would pass for a whole one.
    def get(uri)
      raise unreadable(NO_SERVER) if uri.hostname.size > LONGEST_HOST

      http = OutboundHttp.new(uri.hostname, uri.port)
      TIMEOUTS.each { |name, seconds| http.public_send(:"#{name}=", seconds) }
      http.use_ssl = uri.scheme == "https"
      http.max_retries = 0
      http.ignore_eof = false
      http.ipaddr = uri.hostname.casecmp?(URI(@watch.url).hostname) ? @first_address : public_address(uri.hostname)

      http.start do
        @first_address ||= http.ipaddr
        http.request(Net::HTTP::Get.new(uri, @left ? headers : headers.merge(@watch.sign_in_headers))) do |response|
          return [ response, (read(response) if response.is_a?(Net::HTTPOK)) ]
        end
      end
    end

    # The size counts after decompression.
    def read(response)
      body = "".b
      response.read_body do |chunk|
        body << chunk
        raise unreadable("The answer is larger than #{SIZE_LIMIT / 1.megabyte} MiB. Watch a URL that lists less.", response) if body.bytesize > SIZE_LIMIT
      end
      body
    end

    # A person may watch a URL in their own network. A stranger may not send postie there. postie connects to the address
    # that it looked at, so that the name cannot mean another one a moment later. Nor can the name of the watched URL, which
    # nobody looks at: a redirect to it goes to the address that answered first.
    def public_address(hostname)
      addresses = Addrinfo.getaddrinfo(hostname, nil, nil, :STREAM).map(&:ip_address)
      inside = addresses.any? { |address| IPAddr.new(address).native.then { |ip| INSIDE.any? { it.include?(ip) } } }
      raise unreadable("The URL redirects to #{hostname}, which is inside a private network. Watch that URL itself.") if inside

      addresses.first
    end

    def headers
      @headers ||= {
        "accept" => ACCEPT,
        "user-agent" => "postie/1.0",
        "if-none-match" => (@watch.etag if @conditional),
        "if-modified-since" => (@watch.last_modified if @conditional)
      }.compact
    end

    def explain(response)
      case response
      when Net::HTTPUnauthorized, Net::HTTPForbidden
        if !@watch.signs_in?
          "The server wants a credential. Add one under Sign in."
        elsif @left
          "The URL redirects to #{@left}, and postie gives the credential to no other place. Watch the URL there."
        else
          "The server refused the credential."
        end
      when Net::HTTPNotFound, Net::HTTPGone then "Nothing is at this URL. It moved or is gone."
      when Net::HTTPTooManyRequests then "The server says that postie asks too often."
      when Net::HTTPServerError then "The server has a problem of its own."
      else "postie can read only an answer of 200."
      end
    end

    def unreadable(message, response = nil)
      Watch::Unreadable.new(message, status: response&.code&.to_i, retry_after: (retry_after(response["retry-after"]) if response))
    end

    # Seconds, or a date.
    def retry_after(value)
      return if value.blank?

      wait = value.match?(/\A\d+\z/) ? value.to_i : Time.httpdate(value) - Time.current
      wait.clamp(0, LONGEST_WAIT).seconds
    rescue ArgumentError
      nil
    end

    # An ETag or a date, as the other side wrote it, or nil when a header of postie could not carry it.
    def version(value)
      value if value&.match?(/\A[\x21-\x7E][\x20-\x7E]{0,999}\z/)
    end
end
