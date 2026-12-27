require "test_helper"

class Flow::RuleTest < ActiveSupport::TestCase
  test "each line of a list is a value, also one with a comma" do
    rule = Flow::Rule.new("op" => "is one of", "right" => [ "Doe, Jane", "Smith" ], "value" => {})
    assert_equal "Doe, Jane\nSmith", rule.words

    rule.write(check: "is one of", words: "Doe, Jane\r\n Smith \n\nLee")

    assert_equal [ "Doe, Jane", "Smith", "Lee" ], rule.hash["right"]
  end

  test "a check without a value keeps the one there was, for a person who only tries it" do
    rule = Flow::Rule.new("op" => "is", "right" => "main", "value" => {})

    rule.write(check: "is empty", words: "main")
    assert_not rule.hash.key?("right")

    rule.write(check: "is one of", words: nil)
    assert_equal [ "main" ], rule.hash["right"]
  end

  {
    "push" => { "op" => "is", "right" => "push" },
    7 => { "op" => "is", "right" => "7" },
    false => { "op" => "is false" },
    nil => { "op" => "is empty" },
    [] => { "op" => "is empty" },
    { "id" => 1 } => { "op" => "is not empty" }
  }.each do |value, check|
    test "a new rule about #{value.inspect} matches the event that it comes from" do
      assert_equal check, Flow::Rule.about("body.field", value).hash.except("value")
    end
  end
end
