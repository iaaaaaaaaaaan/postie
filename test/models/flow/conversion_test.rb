require "test_helper"
require "test_helpers/flow_parts_test_helper"

class Flow::ConversionTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  KINDS = Destination.kinds.map(&:kind)
  MENTIONS = { "slack" => %w[ here U04MINAPRK ], "discord" => %w[ 80351110224678912 ], "http" => [] }

  KINDS.product(KINDS).each do |from, to|
    test "a flow for #{from} becomes one that #{to} takes" do
      flow = Flow.new(everything_for(from), from)

      assert_nil Transform.validate(flow.to_transform, from)
      assert_nil Transform.validate(converted(flow, to).to_transform, to)
    end
  end

  test "a limit on a list goes along to another message, and not to an endpoint, where a program reads every item" do
    flow = Flow.new({ "steps" => [ send_step("s1", each_of("body.commits", most: 5)) ] }, "slack")

    assert_equal 5, limit_in(converted(flow, "discord"))
    assert_nil limit_in(converted(flow, "http"))
  end

  {
    [ "Pushed ", " by someone" ] => "Pushed by someone",
    [ "", " Pushed" ] => "Pushed",
    [ "Pushed ", ", at last" ] => "Pushed, at last",
    [ "Pushed ", "" ] => "Pushed"
  }.each do |(before, after), left|
    test "without its mention, #{"#{before}@here#{after}".inspect} is #{left.inspect}" do
      parts = [ words(before), mention("here"), words(after) ].without(words(""))
      conversion = Flow::Conversion.new(Flow.new({ "steps" => [ send_step("s1", *parts) ] }, "slack"), "discord")

      assert_equal [ send_step("s1", words(left)) ], conversion.flow.steps
      assert_equal [ "@here" ], conversion.lost
    end
  end

  private
    # With each format and mention that this kind of destination has.
    def everything_for(kind)
      destination = Destination.find_kind(kind)
      own_formats = destination.for_program? ? [] : [ { "fn" => "localTime" }, link_to_url("event.url") ]
      formats = [ [], *own_formats.zip ].map { |own| [ { "fn" => "first", "n" => 7 }, *own ] }
      fields = formats.map { |some| field("body.title", *some) }
      rules = formats.map { |some| { **rule("body.title", "is not empty"), "value" => value("body.title", *some) } }
      parts = [ *fields, *MENTIONS.fetch(kind).map { |token| mention(token) }, each_of("body.commits", *fields) ]

      { "steps" => [ filter_step("f1", *rules), send_step("s1", *parts, field: destination.field) ] }
    end

    def converted(flow, kind)
      Flow::Conversion.new(flow, kind).flow
    end

    def limit_in(flow)
      flow.text_of(flow.steps.sole).lists.sole.part["most"]
    end
end
