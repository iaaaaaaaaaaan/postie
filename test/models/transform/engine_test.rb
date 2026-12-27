require "test_helper"

class Transform::EngineTest < ActiveSupport::TestCase
  FORWARD = { "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "body" => [ { "t" => "value", "value" => { "path" => "body", "fns" => [] } } ] } } ] }

  # What the process of a large event does in place of its work, and what a delivery then says.
  {
    "never reads" => [ "sleep", "The transform took longer than 10 seconds." ],
    "ends early" => [ "exit", "The transform failed inside postie (crash)." ],
    "ends in the middle of its result" => [ "$stdin.read; puts '{\"refused\":false}'; print '{\"status\":'", "The transform failed inside postie (crash)." ],
    "is killed, as Linux does when memory runs out" => [ "$stdin.read; Process.kill(:KILL, Process.pid)", "The transform stopped because the server ran out of memory." ]
  }.each do |fault, (program, message)|
    test "a process that #{fault} fails its transform and no other, and the reason is in words" do
      stub_const(Transform::Engine, :DEADLINE, 1) do
        stub_const(Transform::Engine, :PROGRAM, program) do
          assert_equal Transform::Failed.new(message), forward("x" * 1.megabyte, large: true)
          assert_instance_of Transform::Sent, forward("x")
        end
      end
    end
  end

  # QuickJS looks at its clock between calls, and this is one call that takes minutes.
  test "a transform that is stuck in one call stops with its process" do
    stuck = "function stuck(text) { return text.repeat(8e6).indexOf(text.repeat(4e6) + 'b') }"

    stub_const(Transform::Engine, :DEADLINE, 2) do
      assert_equal({ fault: "time" }, Timeout.timeout(6) { Transform::Engine.run_apart(stuck, "stuck", "a", **Transform::LARGE_EVENT_LIMITS) })
    end
  end

  test "a result that is too large stops, so postie does not hold it" do
    stub_const(Transform::Engine, :MAX_OUTPUT, 1.megabyte) do
      assert_equal Transform::Failed.new("The result of the transform is larger than 1 MB."), forward("x" * 2.megabytes, large: true)
      assert_instance_of Transform::Sent, forward("x" * (1.megabyte - 100), large: true)
    end
  end

  test "a large event that needs more than its memory is too large to transform" do
    stub_const(Transform, :LARGE_EVENT_LIMITS, { **Transform::LARGE_EVENT_LIMITS, memory_limit: 4.megabytes }) do
      assert_equal Transform::Failed.new("The event is too large to transform. The transform needed more than 4 MB."), forward("x" * 8.megabytes, large: true)
    end
  end

  test "what the process of a large event writes to stderr, which can quote the event, stays out of the log" do
    _, log = capture_subprocess_io do
      stub_const(Transform::Engine, :PROGRAM, "raise $stdin.read") { assert_instance_of Transform::Failed, forward("SECRET", large: true) }
    end

    assert_empty log
  end

  test "the process of a large event gets none of postie's secrets, and Linux ends it before postie when memory runs out" do
    stub_const(Transform::Engine, :PROGRAM, "puts '{\"refused\":false}', JSON.generate(ENV.keys)") do
      assert_empty JSON.parse(Transform::Engine.run_apart("", "")[:json]) & ENV.keys.grep(/RAILS|DATABASE|PATH/)
    end

    Tempfile.create do |score|
      request = [ "function echo(text) { return text }", Transform::LARGE_EVENT_LIMITS, "echo" ].to_json
      stub_const(Transform::Engine, :OOM_SCORE, score.path) { Transform::Engine.serve(StringIO.new("#{request}\ntext"), StringIO.new) }

      assert_equal "1000", File.read(score.path)
    end
  end

  private
    def forward(body, large: false)
      Transform.run(FORWARD, { body:, headers: {}, event: { id: 1, received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }, "http", large:)
    end
end
