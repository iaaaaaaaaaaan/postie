# An error as JSON-RPC has it, with the HTTP status that the transport gives it. What is wrong with the request as such
# has a status of its own. What a method says is an answer, so it goes with 200.
class Mcp::Error < StandardError
  attr_reader :code, :status, :data

  def initialize(code, message, status: :ok, **data)
    super(message)
    @code, @status, @data = code, status, data
  end

  def to_h
    { code:, message:, data: data.presence }.compact
  end

  class << self
    def unreadable = new(-32700, "The body is not JSON in UTF-8.", status: :bad_request)
    def no_request = new(-32600, "The body must be one JSON-RPC 2.0 request or notification.", status: :bad_request)
    def unknown_method(name) = new(-32601, "postie has no method #{name.truncate(100)}.", status: :not_found)
    def header(message) = new(-32020, message, status: :bad_request)
    def version(requested) = new(-32022, "Unsupported protocol version", status: :bad_request, supported: [ Mcp::VERSION ], requested:)
    def incomplete(message) = new(-32602, message, status: :bad_request)

    def invalid(message) = new(-32602, message)
    def not_found(kind) = new(-32023, "postie has no such #{kind}.", kind:)
    def forbidden = new(-32024, "Forbidden", reason: "A person refused this subscription in postie.")
    def exhausted(limit, max) = new(-32025, "That is more than postie takes: #{max} #{limit}.", limit:, max:)
    def unsupported(feature, value) = new(-32026, "postie has no #{value.to_s.truncate(100)} for #{feature}.", feature:, value:)
    def callback(reason) = new(-32027, "The callback URL did not pass the check: #{reason}.", reason:)
  end
end
