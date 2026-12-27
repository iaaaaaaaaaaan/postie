require "test_helper"
require "test_helpers/flow_parts_test_helper"

class FlowTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  test "a new step goes where a person puts it, with an id that no other has" do
    flow = flow_with(send_step("s1"))

    flow.add_step("filter", place: "top", before: "s1")
    route = flow.add_step("route", place: "top", before: "s1")
    one = flow.add_case(route["id"])
    flow.add_step("filter", place: one["id"], before: one["steps"].first["id"])

    assert_equal %w[ s2 s3 ], flow.steps.pluck("id")
    assert_equal %w[ s6 s5 ], one["steps"].pluck("id")
    assert_equal flow.all_steps.size, flow.all_steps.pluck("id").uniq.size
  end

  test "a Route takes over the steps after it, and gives them back when it goes" do
    flow = flow_with(send_step("s1"))

    route = flow.add_step("route", place: "top", before: "s1")
    assert_equal [ [ "route" ], [ "s1" ] ], [ flow.steps.pluck("type"), route["otherwise"].pluck("id") ]

    flow.remove_step(route["id"])
    assert_equal [ "s1" ], flow.steps.pluck("id")
  end

  test "each list in a message has an id, also one that a person pasted" do
    lists = [ each_of("body.commits", id: "e1"), each_of("body.commits", id: "e1"), each_of("body.commits") ]
    flow = flow_with(send_step("s1", *lists))

    assert_equal %w[ e1 e2 e3 ], flow.text_of(flow.steps.first).lists.map { |pill| pill.part["id"] }
  end

  test "what a rule had before its check took none stays with the draft, and is not saved" do
    flow = flow_with(filter_step("s1", { **rule("body.ref", "is empty"), "was" => "main" }))

    assert_equal "main", flow.rules.sole["was"]
    assert_equal [ rule("body.ref", "is empty") ], flow.finished.rules
    assert_equal flow, flow.finished
  end

  private
    def flow_with(*steps)
      Flow.new({ "steps" => steps }, "slack")
    end
end
