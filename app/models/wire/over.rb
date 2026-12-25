# The row of a person who is in it, once nothing there needs somebody: the name of what it was about, and one sentence.
class Wire::Over < Data.define(:id, :name, :words, :status)
  def initialize(status: nil, **) = super
end
