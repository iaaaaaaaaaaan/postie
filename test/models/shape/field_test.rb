require "test_helper"

class Shape::FieldTest < ActiveSupport::TestCase
  # An x is an event with the field and a dot is one without it, half a minute apart.
  {
    "can have stopped after three in a row" => [ "x" * 30 + "...", true ],
    "has not stopped after two" => [ "x" * 400 + "..", false ],
    "has not stopped when postie hardly knew it" => [ "x" * 29 + "." * 20, false ],
    "has not stopped when one in five lacks it" => [ "xxxx." * 40 + "....", false ],
    "can have stopped when one in two hundred lacked it" => [ "x" * 100 + "." + "x" * 100 + "...", true ],
    "has not stopped when some others are often without it" => [ "x" * 40 + "." + "x" * 40 + "." * 20, false ],
    "has not stopped when as many in a row lacked it before" => [ "x" * 300 + ".." + "x" * 100 + "....", false ],
    "can have stopped after more than twice as many as before" => [ "x" * 300 + ".." + "x" * 100 + ".....", true ],
    "can have stopped again after the sender took it back once" => [ "x" * 100 + "....." + "x" * 10 + "." * 11, true ],
    "is back with the next event that has it" => [ "x" * 30 + ".....x", false ]
  }.each do |name, (events, stopped)|
    test "a field #{name}" do
      assert_equal stopped, after(events, every: 30.seconds).stopped?
    end
  end

  test "several events in the same minute are one sign, not several" do
    assert_not_predicate after("x" * 30 + "....", every: 15.seconds), :stopped?
    assert_predicate after("x" * 30 + ".....", every: 15.seconds), :stopped?
  end

  test "a field that nothing replaced stopped for good after a day, and after as many events as it takes to know one" do
    assert_not_predicate after("x" * 30 + "." * 60, every: 1.minute), :stopped_for_good?
    assert_not_predicate after("x" * 30 + "." * 20, every: 2.hours), :stopped_for_good?
    assert_predicate after("x" * 30 + "." * 30, every: 1.hour), :stopped_for_good?
  end

  test "a field that postie told of stays gone until an event has it" do
    told = after("x" * 30 + "...", every: 30.seconds).with(looked: 33)

    assert_predicate told.missed(34, 34.minutes.to_i), :stopped_for_good?
    assert_not_predicate told.seen(34).missed(35, 35.minutes.to_i), :stopped?
  end

  private
    def after(events, every:)
      events.chars.each_with_index.drop(1).reduce(Shape::Field.first(0)) do |field, (event, n)|
        event == "x" ? field.seen(n) : field.missed(n, n * every.to_i)
      end
    end
end
