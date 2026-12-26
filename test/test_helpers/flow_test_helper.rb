module FlowTestHelper
  # A flow that sends these parts: text, or { path: } for a value of the event.
  def sending(*parts) = flow_of("text", parts)

  # The same for an endpoint, which takes a body.
  def posting(*parts) = flow_of("body", parts)

  private
    def flow_of(field, parts)
      parts = parts.map { |part| part.is_a?(String) ? { "t" => "text", "text" => part } : { "t" => "value", "value" => { "path" => part.fetch(:path), "fns" => [] } } }

      { "steps" => [ { "id" => "s1", "type" => "send", "fields" => { field => parts } } ] }
    end
end
