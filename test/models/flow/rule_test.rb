require "test_helper"

class Flow::RuleTest < ActiveSupport::TestCase
  test "each line of a list is a value, also one with a comma, and its spaces are a part of it" do
    rule = Flow::Rule.new("op" => "is one of", "right" => [ "Doe, Jane", "Re " ], "value" => {})
    assert_equal "Doe, Jane\nRe ", rule.words

    rule.write(check: "is one of", words: "Doe, Jane\r\nRe \r\n\r\nLee")

    assert_equal [ "Doe, Jane", "Re ", "Lee" ], rule.hash["right"]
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
