require "test_helper"

class Shape::FieldTest < ActiveSupport::TestCase
  # An x is an event with the field and a dot is one without it, half a minute apart.
  {
    "gone after three in a row" => [ "x" * 30 + "...", true ],
    "not gone after two" => [ "x" * 400 + "..", false ],
    "not gone when postie hardly knew it" => [ "x" * 29 + "...", false ],
    "gone when it hardly knew it, after more of them" => [ "x" * 10 + "." * 9, true ],
    "not gone when the first events lacked it as often" => [ "x" * 9 + "." * 9, false ],
    "not gone when one in five lacks it" => [ "xxxx." * 40 + "....", false ],
    "gone when one in two hundred lacked it" => [ "x" * 100 + "." + "x" * 100 + "...", true ],
    "not gone when as many in a row lacked it before" => [ "x" * 300 + ".." + "x" * 100 + "....", false ],
    "gone after more than twice as many as before" => [ "x" * 300 + ".." + "x" * 100 + ".....", true ],
    "gone again after the sender took it back once" => [ "x" * 100 + "....." + "x" * 10 + "." * 11, true ],
    "back with the next event that has it" => [ "x" * 30 + ".....x", false ]
  }.each do |name, (events, gone)|
    test "a field is #{name}" do
      assert_equal gone, after(events, every: 30)
    end
  end

  test "several events in the same minute are one sign, not several" do
    assert_not after("x" * 30 + "....", every: 15)
    assert after("x" * 30 + ".....", every: 15)
  end

  private
    def after(events, every:)
      at = nil
      field = events.chars.each_with_index.drop(1).reduce(Shape::Field.first(0)) do |field, (event, n)|
        at = n * every
        event == "x" ? field.seen(n) : field.missed(n, at)
      end

      field.missing.positive? && field.gone?(at)
    end
end
