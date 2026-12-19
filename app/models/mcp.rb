# The Model Context Protocol, as far as an AI agent needs it to subscribe to events of postie:
#   https://modelcontextprotocol.io/specification/2026-07-28
#   https://github.com/modelcontextprotocol/ext-events/blob/main/specification/beta/events/events.mdx
# Events need this version or a later one. It has no session, so every request stands for itself.
module Mcp
  VERSION = "2026-07-28"
  EVENTS = "io.modelcontextprotocol/events"
end
