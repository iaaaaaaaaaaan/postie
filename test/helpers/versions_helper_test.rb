require "test_helper"

class VersionsHelperTest < ActionView::TestCase
  STEPS = [ { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => "body.ref", "fns" => [] }, "op" => "is", "right" => "main" } ] }, *sending("Hi ", { path: "body.sender.login" })["steps"] ]
  FLOW = { "mode" => "visual", "steps" => STEPS }
  CODE = { "mode" => "javascript", "code" => "return null" }

  {
    "saved it" => [ FLOW, nil ],
    "changed the message" => [ FLOW, FLOW.merge("steps" => [ STEPS.first, *sending("Hello")["steps"] ]) ],
    "added a step" => [ FLOW, FLOW.merge("steps" => STEPS.last(1)) ],
    "removed a step" => [ FLOW.merge("steps" => STEPS.last(1)), FLOW ],
    "changed what keeps a thread" => [ FLOW.merge("thread" => "body.number"), FLOW ],
    "switched it to JavaScript" => [ CODE, FLOW ],
    "switched it to steps" => [ FLOW, CODE ],
    "changed the code" => [ CODE, CODE.merge("code" => "return { text: 'a' }") ]
  }.each do |words, (transform, before)|
    test "a person #{words}" do
      assert_equal words, what_changed(version(transform), (version(before) if before))
    end
  end

  test "a version for another kind of destination says which" do
    assert_equal "moved it to HTTP endpoint", what_changed(version(FLOW, kind: "http"), version(FLOW))
  end

  test "the fields that a flow reads, and no longer reads" do
    older, newer = version(sending({ path: "body.sender.login" }, { path: "body.ref" })), version(sending({ path: "body.actor.login" }, { path: "body.ref" }))

    assert_dom_equal "Added <code>actor.login</code>. Removed <code>sender.login</code>.", fields_changed(newer, older)
    assert_nil fields_changed(newer, newer)
    assert_nil fields_changed(version(CODE), older)
  end

  private
    def version(transform, kind: "slack")
      Connection::Version.new(kind:, transform:)
    end
end
