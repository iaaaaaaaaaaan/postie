require "test_helper"
require "test_helpers/flow_parts_test_helper"

class Flow::EditsTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  setup do
    rules = %w[ one two three ].map { |name| rule("body.#{name}", "is", name) }
    @flow = Flow.new({ "steps" => [ filter_step("s1", *rules), send_step("s2", words("Hi")) ] }, "slack")
  end

  test "each rule of the page stays, also when the draft lost one meanwhile and the others moved up" do
    page = rules_of_page

    @flow.steps.first["rules"].delete_at(0)
    write "rules" => { "s1" => page }

    assert_equal %w[ body.one body.two body.three ], @flow.rules.map { |rule| rule["value"]["path"] }
    assert_equal %w[ one two three ], @flow.rules.pluck("right")
  end

  test "a check without a value keeps the words that there were, for a person who only tries it" do
    page = rules_of_page

    write "rules" => { "s1" => { "0" => page["0"].merge("check" => "is empty") } }
    assert_equal [ [ "is empty", nil ] ], @flow.rules.map { |rule| rule.values_at("op", "right") }

    write "rules" => { "s1" => { "0" => page["0"].merge("check" => "is one of", "words" => nil) } }
    assert_equal [ [ "is one of", [ "one" ] ] ], @flow.rules.map { |rule| rule.values_at("op", "right") }
  end

  [
    { "t" => "nope" },
    { "t" => "text", "text" => 5 },
    { "t" => "value", "value" => { "path" => "body" } },
    { "t" => "value", "value" => { "path" => "body", "fns" => [ { "fn" => "evil" } ] } },
    { "t" => "each", "list" => { "path" => "body", "fns" => [] }, "parts" => [ { "t" => "nope" } ] },
    5
  ].each do |part|
    test "#{part} is no part of a message" do
      assert_raises(MessageText::Unknown) { write "texts" => { "s2" => [ part ].to_json } }
      assert_equal [ words("Hi") ], @flow.text_of(@flow.steps.last).parts
    end
  end

  private
    def write(fields)
      Flow::Edits.new(@flow, fields, source: sources(:github)).write
    end

    # As the browser sends them.
    def rules_of_page
      rules = @flow.rules.map { |hash| Flow::Rule.new(hash) }
      rules.each_with_index.to_h do |rule, index|
        [ index.to_s, { "pill" => rule.pill.to_json, "check" => rule.check, "words" => rule.words } ]
      end
    end
end
