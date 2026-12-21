require "test_helper"

class SeparateProcessTest < ActiveSupport::TestCase
  test "a command that never reads its input ends at the deadline" do
    started = now
    output, fault = SeparateProcess.run(ruby("sleep 10"), "x" * 4.megabytes, deadline: 1, max_output: 100)

    assert_equal [ "", "time" ], [ output, fault ]
    assert_operator now - started, :<, 3
  end

  test "a command that writes before it has read all of its input gets all of it" do
    output, fault = SeparateProcess.run(ruby("$stdout.write(?x * 1_000_000); $stdout.flush; print $stdin.read.size"), "y" * 1_000_000, deadline: 10, max_output: 2_000_000)

    assert_equal [ "#{"x" * 1_000_000}1000000", "crash" ], [ output, fault ]
  end

  test "a command gets all of an input with a character across the end of a piece" do
    input = "#{"x" * (SeparateProcess::PIECE - 1)}#{"é" * 10}"

    assert_equal [ input.bytesize.to_s, "crash" ], SeparateProcess.run(ruby("print $stdin.read.bytesize"), input, deadline: 10, max_output: 100)
  end

  test "a command without input" do
    assert_equal [ "done", "crash" ], SeparateProcess.run(ruby("print $stdin.read, :done"), "", deadline: 10, max_output: 100)
  end

  private
    def ruby(script) = [ RbConfig.ruby, "--disable-gems", "-e", script ]
    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
