require "test_helper"

class Transform::SandboxTest < ActiveSupport::TestCase
  FORWARD = { "steps" => [ { "id" => "s1", "type" => "send", "fields" => { "body" => [ { "t" => "value", "value" => { "path" => "body", "fns" => [] } } ] } } ] }

  test "a flow gets a process of its own when its event is large or its envelope long" do
    in_place_of_the_sandbox("exit 1") do
      small, long, large = [ [ 1.kilobyte, false ], [ 2.megabytes, false ], [ 1.kilobyte, true ] ].map { |size, large| forward("x" * size, large:) }

      assert_instance_of Transform::Sent, small
      assert_equal "The transform ended without a result. It may need more than 32 MB.", long.message
      assert_equal "The event is too large to transform. The transform ended without a result. It may need more than 64 MB.", large.message
    end
    assert_instance_of Transform::Sent, forward("x" * 2.megabytes, large: true)
  end

  test "a transform that the server stopped when it ran out of memory says so" do
    in_place_of_the_sandbox("$stdin.read; Process.kill(:KILL, Process.pid)") do
      [ forward("x" * 2.megabytes), forward("x", large: true) ].each { assert_equal Transform::Failed.new("The transform stopped because the server ran out of memory."), it }
    end
  end

  test "a result that is too large stops, so postie does not hold it" do
    stub_const(Transform::Sandbox, :MAX_OUTPUT, 1.megabyte) do
      assert_equal Transform::Failed.new("The results of the transform are larger than 1 MB."), forward("x" * 2.megabytes)
    end
  end

  # One call of indexOf that QuickJS cannot interrupt, and that runs for minutes.
  test "a piece of code that never ends stops with its process, and so does what comes after it" do
    stub_const(Transform::Sandbox, :DEADLINE, 2) do
      sandbox = Transform::Sandbox.new(source: "", time_limit: 100, memory_limit: 32.megabytes)
      results = Timeout.timeout(6) { sandbox.evaluate_all([ "'1'", "'a'.repeat(8e6).indexOf('a'.repeat(4e6) + 'b')", "'3'" ]) }

      assert_equal [ { json: "1" }, { fault: "time" }, { fault: "unreached" } ], results
    end
  end

  test "when memory runs out, Linux ends the process of a transform before postie" do
    Tempfile.create do |score|
      stub_const(Transform::Engine, :OOM_SCORE, score.path) do
        Transform::Engine.serve(StringIO.new({ engine: { source: "", time_limit: 100, memory_limit: 1.megabyte }, codes: [ "1" ] }.to_json), StringIO.new)
      end

      assert_equal "1000", File.read(score.path)
    end
  end

  private
    def in_place_of_the_sandbox(script, &)
      stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", script ], &)
    end

    def forward(body, large: false)
      Transform.run(FORWARD, { body:, headers: {}, event: { id: 1, received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }, "http", large:)
    end
end
