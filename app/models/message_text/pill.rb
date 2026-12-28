# A part of a message that is no text: a value of the event, a mention, or a line for each item of a list. The page has
# it as an element that carries the part as JSON.
class MessageText::Pill
  FORMATS = {
    "after" => "text after", "before" => "text before", "count" => "count", "date" => "date", "fallback" => "if empty",
    "first" => "first", "line" => "first line", "link" => "link", "localTime" => "local time", "lower" => "lower",
    "replace" => "replace", "upper" => "upper"
  }

  attr_reader :part

  def self.read(json)
    part = JSON.parse(json)
    raise MessageText::Unknown unless known?(part)

    new(part)
  end

  # Whether a message can have this part.
  def self.known?(part)
    return false unless part.is_a?(Hash)

    case part["t"]
    when "text" then part["text"].is_a?(String)
    when "token" then part["token"].is_a?(String)
    when "value" then known_value?(part["value"])
    when "each" then known_value?(part["list"]) && part["parts"].all? { |inner| known?(inner) }
    end
  end

  def self.known_value?(value)
    return false unless value.is_a?(Hash) && value["path"].is_a?(String) && value["fns"].is_a?(Array)

    value["fns"].all? { |format| FORMATS.key?(format["fn"]) && (format["fn"] != "link" || known_value?(format["url"])) }
  end

  def self.for_field(path)
    new("t" => "value", "value" => { "path" => path, "fns" => [] })
  end

  def self.for_mention(token)
    new("t" => "token", "token" => token)
  end

  def initialize(part)
    @part = part
  end

  def mention?
    part["t"] == "token"
  end

  def list?
    part["t"] == "each"
  end

  def token
    part["token"]
  end

  # What a list says for each of its items.
  def text
    MessageText.new(part["parts"])
  end

  # What it reads of the event, with the formats. A mention reads nothing.
  def value
    part["value"] || part["list"]
  end

  def path
    value["path"]
  end

  def formats
    mention? ? [] : value["fns"]
  end

  def name
    mention? ? "@#{token}" : Event::Fields.short(path)
  end

  # The first "replace", or the second. A number for the place would mean another one once a person changes the others.
  def format_ids
    kinds = formats.pluck("fn")
    kinds.map.with_index { |fn, index| { fn:, nth: kinds.first(index).count(fn) } }
  end

  def format_names
    formats.map { |format| [ FORMATS.fetch(format["fn"]), format["n"] ].compact.join(" ") }
  end

  def with_formats(formats)
    self.class.new("t" => "value", "value" => { "path" => path, "fns" => formats })
  end

  # A person reads the first items of a long list, and a program reads them all.
  def for_each_item(most:)
    self.class.new({ "t" => "each", "list" => value, "sep" => "\n", "most" => most, "parts" => [] }.compact)
  end

  # As JavaScript writes it, because the page looks for a pill by this. Rails would escape an "&".
  def to_json(*)
    JSON.generate(part)
  end
end
