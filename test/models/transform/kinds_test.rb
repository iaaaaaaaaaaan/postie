require "test_helper"

class Transform::KindsTest < ActiveSupport::TestCase
  # Whether each example of a kind passes, the kind with the newest event first. "" has the events without a kind.
  {
    { "push" => [ true ] } => "push passes",
    { "push" => [ false ] } => "nothing here passes",
    { "push" => [ true, false ] } => "some push pass",
    { "push" => [ true ], "star" => [ false ] } => "push passes",
    { "push" => [ true ], "star" => [ true ], "ping" => [ false ] } => "push and star pass",
    { "push" => [ true, false ], "star" => [ true ], "ping" => [ false ] } => "some push and star pass",
    { "push" => [ true ], "star" => [ true ], "issues" => [ true ], "ping" => [ false ] } => "all but ping pass",
    { "push" => [ true ], "star" => [ true, false ], "issues" => [ true ], "ping" => [ false ] } => "push, some star and 1 more pass",
    { **%w[ a b c d e ].index_with([ true ]), **%w[ f g h ].index_with([ false ]) } => "a, b and 3 more pass",
    { "push" => [ true, true ], "star" => [ true ] } => "everything here passes",
    { "" => [ true, true ] } => "everything here passes",
    { "" => [ true, false ] } => "some events pass",
    { "push" => [ true ], "" => [ true, false ] } => "push and some other events pass",
    { "push" => [ true ], "" => [ true ] } => "everything here passes",
    { "push" => [ true ], "too large" => [] } => "push passes",
    { "push" => [ true ], "star" => [ true ], "too large" => [] } => "everything here passes",
    { "push" => [ true ], "star" => [ true ], "issues" => [ true ], "ping" => [ false ], "too large" => [] } => "push, star and 1 more pass"
  }.each do |examples, words|
    test "the editor says that #{words} of #{examples}" do
      assert_equal words, says("passing", examples)["text"]
      assert_equal "takes #{words.sub(/ pass(es)?\z/, "")}", says("taking", examples)["text"]
      assert_equal words.sub(/pass(?=(es)?\z)/, "go"), says("goes", examples)
    end
  end

  test "a filter that nothing passes is a warning once it stops what goes now" do
    [ [ [ false ], [ 1 ], "nothing here passes any more", true ], [ [ false ], [], "nothing here passes", false ], [ [ true, false ], [ 1 ], "some push pass", false ] ].each do |events, stopped, text, warns|
      assert_equal [ text, warns ], says("passing", { "push" => events }, stopped:).values_at("text", "warns")
    end
  end

  test "the title has every kind, however many there are" do
    assert_equal "Of the events that Input has, this lets through: a, b, some c, d", says("passing", { "a" => [ true ], "b" => [ true ], "c" => [ true, false ], "d" => [ true ] })["title"]
  end

  test "the editor names the kinds whose newest event is too large to show" do
    { [ "push" ] => "The newest push is", %w[ push star ] => "The newest push and star are", [ nil, "push" ] => "The newest event without a kind and push are" }.each do |missed, start|
      groups = missed.map { { topic: it, missed: true } } + [ { topic: "ping", missed: false } ]
      assert_equal "#{start} too large to show. The editor has room for events of up to 2 MB, and for 10 MB in all.", call("tooLarge(#{groups.to_json})")
    end
    assert_equal "The newest event is too large to show. The editor has room for events of up to 2 MB, and for 10 MB in all.", call("tooLarge([ { topic: null, missed: true } ])")
    assert_equal false, call('tooLarge([ { topic: "ping", missed: false } ])')
  end

  private
    def says(function, examples, stopped: [])
      groups = examples.map { |topic, events| { topic: topic.presence, events: } }
      call("#{function}(#{groups.to_json}, (event) => event, () => #{stopped.to_json})")
    end

    def call(code)
      vm = Quickjs::VM.new
      vm.import(%w[ passing taking goes tooLarge ], from: Rails.root.join("app/javascript/editor/kinds.js").read)
      JSON.parse(vm.eval_code("JSON.stringify(#{code})"))
    end
end
