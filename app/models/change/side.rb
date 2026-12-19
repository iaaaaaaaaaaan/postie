# What one thing was before a change, or is after it. The log keeps the value, or a part of it when the rest can be a key or
# is too long, or nothing but a word when it is a secret.
class Change::Side < Data.define(:kept, :text, :value)
  LONGEST = 1000 # characters. It bounds the table, and nobody reads more on one line.

  def initialize(kept:, text:, value: nil) = super

  class << self
    def whole(value, text = value.to_s)
      text.length > LONGEST ? new(kept: "part", text: "#{text.first(80)}…") : new(kept: "whole", text:, value:)
    end

    def word(text) = new(kept: "word", text:)

    def address(text)
      shown = Change::Address.without_keys(text)
      shown == text ? whole(text) : whole(shown).with(kept: "part", value: nil)
    end
  end

  NOTHING = whole(nil, "none")
  SECRET = word("saved")

  def whole? = kept == "whole"
  def word? = kept == "word"
  def nothing? = whole? && value.nil?
end
