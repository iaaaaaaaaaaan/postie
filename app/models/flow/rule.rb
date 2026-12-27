# A rule of a filter or of a case, as a person writes it. Its hash is the one in the flow.
class Flow::Rule
  UNARY = [ "is empty", "is not empty", "is true", "is false" ]
  CHECKS = {
    text: [ "is", "is not", "is one of", "contains", "starts with", "ends with", "is empty", "is not empty" ],
    number: [ "is", "is not", "is one of", "greater than", "less than" ],
    bool: [ "is true", "is false" ],
    list: [ "contains", "is empty", "is not empty" ],
    object: [ "is empty", "is not empty" ],
    missing: [ "is empty", "is not empty" ]
  }

  attr_reader :hash

  # The one that this value passes, such as "ref is refs/heads/main".
  def self.about(path, value)
    rule = new("value" => { "path" => path, "fns" => [] })
    rule.pass(value)
    rule
  end

  def initialize(hash)
    @hash = hash
  end

  def check
    hash["op"]
  end

  def path
    hash["value"]["path"]
  end

  def pill
    MessageText::Pill.new("t" => "value", "value" => hash["value"])
  end

  def unary?
    UNARY.include?(check)
  end

  def list?
    check == "is one of"
  end

  # What a person reads and writes. The values of a list stand on a line each.
  def words
    Array(hash["right"]).join("\n")
  end

  # Of these kinds of value, a person picks one that fits what the event has.
  def checks_for(value)
    CHECKS.fetch(ShownValue.new(value).kind) | [ check ]
  end

  def pass(value)
    case value
    when true then hash["op"] = "is true"
    when false then hash["op"] = "is false"
    when nil, "", [], {} then hash["op"] = "is empty"
    when Array, Hash then hash["op"] = "is not empty"
    else hash.update("op" => "is", "right" => value.to_s)
    end
  end

  # A check without a value keeps the one there was, for a person who only tries it.
  def write(check:, words:)
    words ||= hash["was"] || ""
    hash["op"] = check
    if unary?
      hash["was"] = words
      hash.delete("right")
    else
      hash.delete("was")
      values = words.lines.map(&:strip).compact_blank
      hash["right"] = list? ? values : values.join(", ")
    end
  end

  def takes_values?
    check.in?([ "is", "is one of" ])
  end

  # No field has two values at once, so a second one joins the first.
  def add(value)
    values = Array(hash["right"])
    hash.update("op" => "is one of", "right" => values | [ value ])
  end
end
