# A part of a message that is no text: a value of the event, a mention, or a line for each item of a list. The page has
# it as an element that carries the part as JSON.
class MessageText::Pill
  FORMATS = {
    "after" => "text after", "before" => "text before", "count" => "count", "date" => "date", "fallback" => "if empty",
    "line" => "first line", "link" => "link", "localTime" => "local time", "lower" => "lower", "replace" => "replace",
    "upper" => "upper"
  }

  attr_reader :part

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
    value["fns"]
  end

  def name
    mention? ? "@#{token}" : Event::Fields.short(path)
  end

  def format_names
    return [] if mention?

    formats.map { |format| format["fn"] == "first" ? "first #{format["n"]}" : FORMATS.fetch(format["fn"]) }
  end

  def with_formats(formats)
    self.class.new("t" => "value", "value" => { "path" => path, "fns" => formats })
  end

  # A person reads the first items of a long list, and a program reads them all.
  def for_each_item(most:)
    self.class.new({ "t" => "each", "list" => value, "sep" => "\n", "most" => most, "parts" => [] }.compact)
  end

  def to_json(*)
    part.to_json
  end
end
