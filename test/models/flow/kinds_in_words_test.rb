require "test_helper"

class Flow::KindsInWordsTest < ActiveSupport::TestCase
  Kind = Data.define(:topic, :events)

  # Whether each example of a kind passes, the kind with the newest event first.
  {
    { "push" => [ true ] } => "push passes",
    { "push" => [ false ] } => "nothing here passes",
    { "push" => [ true, false ] } => "some push pass",
    { "push" => [ true ], "star" => [ false ] } => "push passes",
    { "push" => [ true ], "star" => [ true ], "ping" => [ false ] } => "push and star pass",
    { "push" => [ true, false ], "star" => [ true ], "ping" => [ false ] } => "some push and star pass",
    { "push" => [ true ], "star" => [ true, false ], "ping" => [ true ] } => "push, some star and 1 more pass",
    { "push" => [ true, true ], "star" => [ true ] } => "everything here passes",
    { nil => [ true, true ] } => "everything here passes",
    { nil => [ true, false ] } => "some events pass",
    { "push" => [ true ], nil => [ true, false ] } => "push and some other events pass"
  }.each do |examples, words|
    test "#{examples} says that #{words}" do
      kinds = Flow::KindsInWords.new(examples.map { |topic, events| Kind.new(topic:, events:) }) { |passes| passes }

      assert_equal words, "#{kinds} #{kinds.one? ? "passes" : "pass"}"
    end
  end
end
