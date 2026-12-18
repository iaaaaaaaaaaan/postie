# Runs transforms in a process of its own, which postie can end and can afford to lose.
#
# QuickJS looks at its clock between calls, never inside one, and a single call that searches a long text for
# a long text can run for minutes. A flow of steps counts what it reads to stay clear of that. The code of a
# person cannot be counted, so only the end of its process stops it. And at its memory limit QuickJS can, once
# in a while, crash the process it runs in.
class Transform::Sandbox
  DEADLINE = 5 # seconds, to start the process and run every piece of code
  MAX_OUTPUT = 16.megabytes # of all results together, which postie holds at once

  # Ruby without gems starts in a few hundredths of a second. It gets no environment, so nothing of postie's, and
  # no stderr, since an error of Ruby can quote what the code returned, and stderr is in postie's log.
  COMMAND = [
    RbConfig.ruby, "--disable-gems", "-EUTF-8", *Gem.loaded_specs.fetch("quickjs").full_require_paths.map { "-I#{it}" },
    "-rjson", "-rquickjs", "-r#{File.expand_path("engine.rb", __dir__)}", "-e", "Transform::Engine.serve($stdin, $stdout)"
  ]

  def initialize(**engine)
    @engine = engine
  end

  # What Transform::Engine#evaluate gives for each piece of code. Code that outlives the deadline has the fault
  # "time", code that ends the process "crash", code with too large a result "size", and the code after it "unreached".
  def evaluate_all(codes)
    results, fault = run({ engine: @engine, codes: }.to_json)
    missing = codes.size - results.size

    results + [ fault, *[ "unreached" ] * codes.size ].first(missing).map { { fault: it } }
  end

  private
    def run(request)
      deadline = now + DEADLINE
      output, fault = +"", "time"

      IO.popen(COMMAND, "r+", err: File::NULL, unsetenv_others: true, rlimit_cpu: DEADLINE + 1) do |process|
        process.write request
        process.close_write
        while (left = deadline - now).positive? && process.wait_readable(left)
          output << process.read_nonblock(64.kilobytes)
          break fault = "size" if output.bytesize > MAX_OUTPUT
        end
      rescue EOFError, Errno::EPIPE
        fault = "crash"
      ensure
        Process.kill(:KILL, process.pid)
      end

      [ output.force_encoding(Encoding::UTF_8).lines.grep(/\n\z/).map { JSON.parse(it, symbolize_names: true) }, fault ]
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
