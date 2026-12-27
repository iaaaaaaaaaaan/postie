# A flow for another kind of destination. Each Send keeps its text, without the formats and the mentions that this kind
# lacks.
class Flow::Conversion
  def initialize(flow, kind)
    @flow = flow
    @kind = kind
    @destination = Destination.find_kind(kind)
  end

  def flow
    converted = Flow.new(@flow.to_transform, @kind)
    converted.sends.each { |step| step["fields"] = { @destination.field => text_from(@flow.find(step["id"])).parts } }
    converted.rules.each { |rule| rule["value"] = value_from(rule["value"]) }
    converted
  end

  # The names of the mentions that it leaves out, such as @here.
  def lost
    pills = @flow.sends.flat_map { |step| @flow.text_of(step).every_pill }
    pills.select { |pill| unknown?(pill) }.map(&:name).uniq
  end

  private
    def unknown?(pill)
      pill.mention? && !@destination.calls?(pill.token)
    end

    def text_from(step)
      converted @flow.text_of(step)
    end

    def converted(text)
      parts = text.without_pills { |pill| unknown?(pill) }.parts
      MessageText.new(parts.map { |part| part_from(part) })
    end

    def part_from(part)
      case part["t"]
      when "value" then part.merge("value" => value_from(part["value"]))
      when "each" then list_from(part)
      else part
      end
    end

    # A program reads every item of a list, where a message counts those over its limit.
    def list_from(part)
      list = part.merge("list" => value_from(part["list"]), "parts" => converted(MessageText.new(part["parts"])).parts)
      @destination.for_program? ? list.except("most") : list
    end

    def value_from(value)
      return value unless @destination.for_program?

      value.merge("fns" => value["fns"].reject { |format| Destination::CHAT_FORMATS.include?(format["fn"]) })
    end
end
