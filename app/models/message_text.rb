# The text of a message as a flow keeps it: a list of parts, which are texts and pills.
class MessageText
  attr_reader :parts

  GONE = "\0" # in the place of a pill

  # A page sent what no person can write here.
  class Unknown < StandardError
  end

  # From the page, where a line break and a pill are elements, and a pill brings a space behind it.
  def self.read(json)
    parts = JSON.parse(json)
    raise Unknown unless parts.all? { |part| Pill.known?(part) }

    new(parts).tidied
  end

  def initialize(parts)
    @parts = parts || []
  end

  def pills
    parts.reject { |part| text?(part) }.map { |part| Pill.new(part) }
  end

  # Also those in the text for each item of a list.
  def every_pill
    pills.flat_map { |pill| [ pill, *(pill.text.every_pill if pill.list?) ] }
  end

  def lists
    pills.select(&:list?)
  end

  def blank?
    parts.empty?
  end

  # Neighbors in one, and without the space that nobody typed, which is the one behind a pill at the end of a line.
  def tidied
    kept = []
    parts.each do |part|
      if text?(part) && kept.any? && text?(kept.last)
        kept.last["text"] += part["text"]
      else
        kept << part.dup
      end
    end
    self.class.new(without_spaces_at_line_ends(kept).reject { |part| part["text"] == "" })
  end

  # A field that a person took from one item of a list, such as commits.0.message, is that field of each.
  def about_items_of(list_path)
    of_item = /\A#{Regexp.escape(list_path)}\.\d+(\.|\z)/
    parts = self.parts.map do |part|
      part["t"] == "value" ? part.deep_merge("value" => { "path" => part["value"]["path"].sub(of_item, "") }) : part
    end
    self.class.new(parts)
  end

  # Without the pills that the block refuses, and without the space that each had to itself.
  def without_pills
    left = parts.map { |part| !text?(part) && yield(Pill.new(part)) ? { "t" => "text", "text" => GONE } : part }
    closed = self.class.new(left).tidied.parts.map do |part|
      text?(part) ? part.merge("text" => part["text"].gsub(/ \0|(?<=\A|\n)\0 |\0/, "")) : part
    end
    self.class.new(closed).tidied
  end

  # The calls such as @here that a person typed as words, which call nobody. One in an address is none.
  def typed_calls(calls)
    calls.select { |call| words.match?(/(?<![\w.`|-])#{Regexp.escape(call)}(?![\w-]|\.\w)/) }
  end

  private
    def text?(part)
      part["t"] == "text"
    end

    def without_spaces_at_line_ends(parts)
      parts.each_cons(2) do |pill, text|
        next if text?(pill) || !text?(text)

        line_end = text.equal?(parts.last) ? /\A (?=\n|\z)/ : /\A (?=\n)/
        text["text"] = text["text"].sub(line_end, "")
      end
      parts
    end

    def words
      parts.map { |part|
        if text?(part)
          part["text"]
        elsif part["t"] == "each"
          "\n#{self.class.new(part["parts"]).send(:words)}\n"
        else
          "x"
        end
      }.join
    end
end
