# Where an AI agent signs in and subscribes. Like HooksController, it reads the body itself, so that no log has it. Whoever
# has no token learns nothing here, not even what postie would say to a body.
class McpController < ActionController::Metal
  include ActionController::HttpAuthentication::Token::ControllerMethods

  MAX_BODY_SIZE = 64.kilobytes

  def create
    if foreign_page?
      reply :forbidden
    elsif !request.post?
      reply :method_not_allowed, "allow" => "POST"
    elsif agent.nil?
      reply :unauthorized, "www-authenticate" => "Bearer"
    elsif request.content_length > MAX_BODY_SIZE
      reply :content_too_large
    else
      answer
    end
  end

  private
    def agent
      @agent ||= authenticate_with_http_token { |token| Destination::Agent.signed_in_with(token) }
    end

    # A browser names the page that sends a request. An agent is no page, and no page of another site speaks for one.
    def foreign_page?
      request.headers["Origin"].present? && request.headers["Origin"] != request.base_url
    end

    def answer
      message = Mcp::Request.new(request.raw_post, request.headers)
      return reply(:accepted) if message.notification?

      reply_json :ok, id: message.id, result: Mcp::Server.new(agent).answer(message)
    rescue Mcp::Error => error
      reply_json error.status, id: message&.id, error: error.to_h
    end

    def reply_json(status, id:, **content)
      reply status, "content-type" => "application/json"
      self.response_body = JSON.generate({ jsonrpc: "2.0", id:, **content }.compact)
    end

    def reply(status, headers = {})
      self.status = status
      self.headers.merge! headers
      self.response_body = ""
    end
end
