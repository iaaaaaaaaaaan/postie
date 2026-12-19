require "test_helpers/endpoint_test_helper"

# An AI agent as its side of MCP Events looks: it calls /mcp, and takes events at an endpoint that answers the check of
# its URL. Written from the specification, with nothing of the code under test.
module AgentTestHelper
  extend ActiveSupport::Concern
  include EndpointTestHelper

  SECRET = "whsec_#{Base64.strict_encode64("a" * 32)}"
  OTHER_SECRET = "whsec_#{Base64.strict_encode64("b" * 32)}"

  private
    def create_agent(name: "Release bot", **config)
      Destination::Agent.create!(name:, **config)
    end

    # Takes the check of its URL, and gives every event the answer of the block.
    def start_agent_endpoint(&answer)
      start_endpoint do |request|
        body = JSON.parse(request.body)
        body["type"] == "verification" ? [ 200, {}, [ { challenge: body["challenge"] }.to_json ] ] : (answer ? answer.call(request) : [ 204, {}, [] ])
      end
    end

    # One request of the protocol. Headers that are nil are left out.
    def mcp(method, params = {}, token: @agent.new_access_token, headers: {}, meta: {}, id: 1, **options)
      meta = { "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientInfo": { name: "test", version: "1" }, "io.modelcontextprotocol/clientCapabilities": {}, **meta }.compact
      body = { jsonrpc: "2.0", id:, method:, params: { **params, _meta: meta } }.compact

      post mcp_path, params: body.to_json, **options, headers: {
        "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream", "Authorization" => ("Bearer #{token}" if token),
        "MCP-Protocol-Version" => "2026-07-28", "Mcp-Method" => method, "Mcp-Name" => (params[:name] if method.start_with?("events/")), **headers
      }.compact
      response.parsed_body
    end

    def subscribe(url, source: sources(:github), secret: SECRET, token: @agent.new_access_token, **params)
      mcp("events/subscribe", { name: "webhook.received", arguments: { source: source.id.to_s }, delivery: { mode: "webhook", url:, secret: }, **params }, token:)
    end

    def unsubscribe(url, source: sources(:github), token: @agent.new_access_token)
      mcp("events/unsubscribe", { name: "webhook.received", arguments: { source: source.id.to_s }, delivery: { url: } }, token:)
    end

    # A subscription without its way through /mcp, which a person approved.
    def subscription_of(agent, url, source: sources(:github), approved: true, ends_at: 1.day.from_now)
      agent.subscribe(source, url:, secret: SECRET, ends_at:).tap { it.approve(users(:one)) if approved }
    end

    def receive(source = sources(:github), **payload)
      source.events.create!(headers: {}, body: payload.to_json)
    end
end
