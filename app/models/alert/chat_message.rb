# An alert as a message of a chat, made by a flow, as every message there. The names in it are values of that flow, so
# they are only text there and call nobody.
class Alert::ChatMessage
  def initialize(alert)
    @alert = alert
    @values = []
  end

  # Gives what a transform gives.
  def make
    parts = [ text("#{@alert.good? ? "✅" : "⚠️"} *"), value(@alert.title), text("*"), *sentences, *link ]
    flow = { steps: [ { id: "s1", type: "send", fields: { text: parts } } ] }

    Transform.run(flow, { values: @values }, @alert.destination.kind)
  end

  private
    def sentences
      @alert.sentences.flat_map { |sentence| [ text("\n"), *Array(sentence).flat_map { |part| parts_of(part) } ] }
    end

    def parts_of(part)
      if part.is_a?(String)
        [ value(part) ]
      elsif part.key?("time")
        [ value(part["time"], { fn: "localTime" }) ]
      else
        [ text("`"), value(part.fetch("code")), text("`") ]
      end
    end

    def link
      if @alert.url
        [ text("\n"), value(@alert.link_text, { fn: "link", url: path_of(@alert.url) }) ]
      end
    end

    def text(words)
      { t: "text", text: words }
    end

    def value(value, *formats)
      { t: "value", value: { **path_of(value), fns: formats } }
    end

    def path_of(value)
      @values << value
      { path: "values.#{@values.size - 1}", fns: [] }
    end
end
