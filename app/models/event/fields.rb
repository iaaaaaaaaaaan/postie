# The fields of an event that a flow can read, each with its path and its value.
class Event::Fields
  ROOTS = %w[ body headers event source ]
  DEEPEST = 6
  MOST = 2000

  Field = Data.define(:path, :value)

  def self.short(path)
    path.delete_prefix("body.").delete_prefix("headers.").presence || "the item"
  end

  # A path joins its keys with dots, so a flow cannot read a key with a dot or without a name, nor what is under it.
  def self.readable?(key)
    key != "" && key.exclude?(".")
  end

  # What is right under a value, by key. The items of a list have their numbers.
  def self.children_of(value)
    case value
    when Hash then value.to_a
    when Array then value.each_with_index.map { |item, index| [ index.to_s, item ] }
    else []
    end
  end

  def initialize(event)
    @envelope = JSON.parse(event.envelope_json, allow_duplicate_key: true)
  end

  attr_reader :envelope

  def all
    ROOTS.flat_map { |root| under(@envelope[root], root) }.first(MOST)
  end

  # Those of the first item of a list, by their names in the item.
  def of_items(list_path)
    item = Array.wrap(at(list_path)).first
    return [] if item.nil?

    item.is_a?(Hash) ? under(item).first(MOST) : [ Field.new("", item) ]
  end

  def at(path)
    path.split(".").reduce(@envelope) do |value, key|
      case value
      when Hash then value[key]
      when Array then value[key.to_i] if key.match?(/\A\d+\z/)
      end
    end
  end

  private
    def under(value, path = nil, depth = 1)
      return [] unless value.is_a?(Hash) && depth <= DEEPEST

      value.select { |key, _| self.class.readable?(key) }.flat_map do |key, child|
        name = [ path, key ].compact.join(".")
        [ Field.new(name, child), *under(child, name, depth + 1) ]
      end
    end
end
