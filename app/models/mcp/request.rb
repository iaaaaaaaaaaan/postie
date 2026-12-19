# One JSON-RPC message of a client. Its HTTP headers repeat what the body says, for whatever stands between the client and
# postie, so the two have to agree: https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http#request-metadata
class Mcp::Request
  META = "io.modelcontextprotocol/"
  NAMED = /\Aevents\/(poll|stream|subscribe|unsubscribe)\z/
  ENCODED = /\A=\?base64\?(.*)\?=\z/

  attr_reader :id, :method, :params

  def initialize(body, headers)
    message = JSON.parse(body.dup.force_encoding(Encoding::UTF_8), allow_duplicate_key: false)
    raise Mcp::Error.no_request unless message.is_a?(Hash) && message["jsonrpc"] == "2.0" && message["method"].is_a?(String)

    @headers, @method, @params = headers, message["method"], message.fetch("params", {})
    @notification = !message.key?("id")
    @id = message["id"] if message["id"].is_a?(String) || message["id"].is_a?(Integer)
    raise Mcp::Error.no_request unless @params.is_a?(Hash) && (@id || @notification)
  rescue JSON::ParserError, EncodingError
    raise Mcp::Error.unreadable
  end

  def notification? = @notification

  def check
    check_version
    raise Mcp::Error.incomplete("_meta has no #{META}clientCapabilities.") unless meta["clientCapabilities"].is_a?(Hash)

    check_header "Mcp-Method", method
    check_header "Mcp-Name", params["name"] if method.match?(NAMED)
  end

  private
    def meta
      given = params["_meta"]
      given.is_a?(Hash) ? given.transform_keys { it.delete_prefix(META) } : {}
    end

    # An older client gives its version in other places, and learns here which one postie speaks.
    def check_version
      header, stated = @headers["MCP-Protocol-Version"], meta["protocolVersion"]
      raise Mcp::Error.version(params["protocolVersion"]) if method == "initialize"
      raise Mcp::Error.version(header) if header && header != Mcp::VERSION && [ nil, header ].include?(stated)
      raise Mcp::Error.incomplete("_meta has no #{META}protocolVersion.") if stated.nil?

      check_header "MCP-Protocol-Version", stated
      raise Mcp::Error.version(stated) unless stated == Mcp::VERSION
    end

    def check_header(name, value)
      given = @headers[name]
      given = given[ENCODED, 1].unpack1("m").force_encoding(Encoding::UTF_8) if given&.match?(ENCODED)

      raise Mcp::Error.header("The header #{name} is missing.") if given.blank?
      raise Mcp::Error.header("The header #{name} and the body differ.") unless given == value
    end
end
