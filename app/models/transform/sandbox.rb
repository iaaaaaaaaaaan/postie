# Runs transforms in a process of its own, which postie can end and can afford to lose.
#
# QuickJS looks at its clock between calls, never inside one, and a single call that searches a long text for
# a long text can run for minutes. A flow of steps counts what it reads to stay clear of that. The code of a
# person cannot be counted, so only the end of its process stops it. And at its memory limit QuickJS can, once
# in a while, crash the process it runs in.
class Transform::Sandbox
  DEADLINE = 5 # seconds, to start the process and run every piece of code
  MAX_OUTPUT = 16.megabytes # of all results together, which postie holds at once

  # Ruby without gems starts in a few hundredths of a second.
  COMMAND = [
    RbConfig.ruby, "--disable-gems", "-EUTF-8", *Gem.loaded_specs.fetch("quickjs").full_require_paths.map { "-I#{it}" },
    "-rjson", "-rquickjs", "-r#{File.expand_path("engine.rb", __dir__)}", "-e", "Transform::Engine.serve($stdin, $stdout)"
  ]

  def initialize(**engine)
    @engine = engine
  end

  # What Transform::Engine#evaluate gives for each piece of code. Code that outlives the deadline has the fault
  # "time", code that ends the process "crash", code with too large a result "size", and the code after it "unreached".
  # A process that something else ended, as Linux does when memory runs out, has "killed".
  def evaluate_all(codes)
    results, fault = run({ engine: @engine, codes: }.to_json)
    missing = codes.size - results.size

    results + [ fault, *[ "unreached" ] * codes.size ].first(missing).map { { fault: it } }
  end

  private
    def run(request)
      output, fault = SeparateProcess.run(COMMAND, request, deadline: DEADLINE, max_output: MAX_OUTPUT)

      [ output.lines.grep(/\n\z/).map { JSON.parse(it, symbolize_names: true) }, fault ]
    end
end
