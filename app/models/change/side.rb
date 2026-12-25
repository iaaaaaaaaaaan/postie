# What one thing was before a change, or is after it. The log keeps the value only where postie knows that there is no key
# in it, because a person picked it and did not type it, or where it is a name. Else it keeps a word.
class Change::Side < Data.define(:kept, :text, :value)
  LONGEST = 1000 # characters. It bounds the table, and nobody reads more on one line.

  def initialize(kept:, text:, value: nil) = super

  class << self
    def whole(value, text = value.to_s)
      text.length > LONGEST ? word("#{text.first(80)}…") : new(kept: "whole", text:, value:)
    end

    def word(text) = new(kept: "word", text:)

    # Until when something works. The page that shows it finds the words, in the zone of the person who reads it.
    def until_time(time) = new(kept: "until", text: time.iso8601)

    def address(text)
      place = Change::Place.of(text)
      place ? word("at #{place}") : TYPED
    end
  end

  NOTHING = whole(nil, "none")
  SECRET = new(kept: "secret", text: "saved")
  TYPED = word("saved")

  def whole? = kept == "whole"
  def secret? = kept == "secret"
  def until? = kept == "until"
  def nothing? = whole? && value.nil?
  def place? = kept == "word" && text.start_with?("at ")

  # Only that there is something, such as a secret or a text that a person typed.
  def mere? = secret? || (kept == "word" && text.in?(%w[ saved linked ]))
end
