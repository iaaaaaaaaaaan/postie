module FlowTestHelper
  # A flow that sends these parts: text, or { path: } for a value of the event.
  def sending(*parts)
    text = parts.map { |part| part.is_a?(String) ? { "t" => "text", "text" => part } : { "t" => "value", "value" => { "path" => part.fetch(:path), "fns" => [] } } }

    { "mode" => "visual", "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "text" => text } } ] }
  end
end
