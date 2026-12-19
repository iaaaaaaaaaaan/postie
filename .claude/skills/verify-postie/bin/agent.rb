#!/usr/bin/env ruby
# An AI agent for a run: one call to its /mcp, as the MCP specification has it, with events that go to the fake Slack.
#   agent.rb RUN_ID discover|list
#   agent.rb RUN_ID subscribe|unsubscribe SOURCE_ID [PATH]
# The access token is in tmp/verify/RUN_ID/agent_token. Prints the status and the result or the error.
require "json"
require "net/http"

run, call, source, path = ARGV
dir = File.expand_path("../../../../tmp/verify/#{run}", __dir__)
read = ->(name) { File.read(File.join(dir, name)).strip }

method = call == "discover" ? "server/discover" : "events/#{call}"
params = source ? { name: "webhook.received", arguments: { source: }, delivery: { url: "#{read["slack_url"]}#{path || "/agent?key=demo-key"}" } } : {}
params[:delivery].merge!(mode: "webhook", secret: "whsec_#{[ "a" * 32 ].pack("m0")}") if call == "subscribe"
params[:_meta] = { "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientInfo": { name: "verify", version: "1" }, "io.modelcontextprotocol/clientCapabilities": {} }

headers = {
  "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream", "Authorization" => "Bearer #{read["agent_token"]}",
  "MCP-Protocol-Version" => "2026-07-28", "Mcp-Method" => method, "Mcp-Name" => params[:name]
}.compact
response = Net::HTTP.post(URI("http://127.0.0.1:#{read["port"]}/mcp"), JSON.generate(jsonrpc: "2.0", id: 1, method:, params:), headers)
answer = JSON.parse(response.body) unless response.body.empty?
puts response.code, *(JSON.pretty_generate(answer["result"] || answer["error"]) if answer)
