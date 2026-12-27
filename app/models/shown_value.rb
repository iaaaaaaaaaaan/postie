# A value of an event in the few words that a pill, a rule or a row of the event has room for.
class ShownValue
  def initialize(value)
    @value = value
  end

  def kind
    case @value
    when nil, "" then :missing
    when Array then :list
    when Hash then :object
    when String then :text
    when Numeric then :number
    else :bool
    end
  end

  def words(length = 40)
    case @value
    when nil then "—"
    when "" then '""'
    when Array then "#{@value.size} #{"item".pluralize(@value.size)}"
    when Hash then "{#{@value.size} #{"key".pluralize(@value.size)}}"
    else @value.to_s.gsub("\n", "⏎ ").truncate(length, omission: "…")
    end
  end
end
