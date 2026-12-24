require "test_helper"

# The flow as the editor holds it, in app/javascript/editor/model.js.
class Transform::ModelTest < ActiveSupport::TestCase
  test "a flow that moves to another tracker keeps every field that both have" do
    fields = { title: "reason", body: "status", key: "dispute", state: "state" }.transform_values { |path| [ { t: "value", value: { path: "body.#{path}", fns: [] } } ] }
    flow = { mode: "visual", steps: [ { id: "s1", type: "send", fields: { **fields, labels: [ { t: "text", text: "billing" } ] } } ] }

    assert_equal({ mode: "visual", steps: [ { id: "s1", type: "send", fields: } ] }.as_json, moved(flow, "github_issues", "linear"))
  end

  private
    def moved(flow, from, to)
      vm = Quickjs::VM.new(features: [ Quickjs::POLYFILL_CRYPTO ])
      vm.eval_code(Transform::SOURCE)
      vm.import(%w[ compact convert ], from: Rails.root.join("app/javascript/editor/model.js").read)

      JSON.parse(vm.eval_code("JSON.stringify(compact(convert(#{flow.to_json}, PostieEdges.destinations.#{from}, PostieEdges.destinations.#{to}).flow))"))
    end
end
