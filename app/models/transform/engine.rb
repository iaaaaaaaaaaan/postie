# Runs one function of postie's JavaScript in QuickJS, in a VM of its own with a time limit and a memory limit. Gives the JSON
# text that the function returns, as { json: }, or why there is none, as { fault: }. core.js catches the error of memory that
# ran out, so refused: true says that the VM had no more to give.
#
# It uses nothing of Rails, since the process of a large event loads only this file.
module Transform
  module Engine
    extend self

    DEADLINE = 15 # seconds, to start the process of a large event and to run
    MAX_OUTPUT = 64 * 1024 * 1024 # bytes, which postie holds at once
    OOM_SCORE = "/proc/self/oom_score_adj" # of Linux, which ends the process with the highest first when memory runs out
    PROGRAM = "Transform::Engine.serve($stdin, $stdout)" # of the process of a large event
    SCRIPTS = Hash.new { |scripts, source| scripts[source] = Quickjs.compile(source) } # which a VM loads in a millisecond

    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not.
    def run(source, function, *arguments, **limits)
      within(source, **limits) { |vm| vm.eval_code("#{function}(#{arguments.map { JSON.generate(it) }.join(", ")})") }
    end

    # The same in a process of its own, for a large event, which takes so much memory that the server can run out of it. Then
    # Linux ends this process and not postie, and the fault is "killed".
    #
    # The process gets no environment, so nothing of postie's, and no stderr, since an error of Ruby can quote the event, and
    # stderr is in postie's log. Each side writes a line of JSON, and then its long text as it is, without a second escape.
    def run_apart(source, *call, input, **limits)
      answer, json = IO.popen(command, "r+b", err: File::NULL, unsetenv_others: true) do |process|
        Timeout.timeout(DEADLINE) do
          process.puts JSON.generate([ source, limits, *call ])
          process.write input
          process.close_write
          [ process.gets, process.read(MAX_OUTPUT) ]
        end
      rescue Errno::EPIPE # It ended before it had read all.
      rescue Timeout::Error # QuickJS looks at its clock between calls, and never inside one.
        Process.kill(:KILL, process.pid)
        return { fault: "time" }
      end

      if json&.end_with?("\n") then { json:, **JSON.parse(answer, symbolize_names: true) }
      elsif json&.bytesize == MAX_OUTPUT then { fault: "size" }
      else { fault: $?.termsig == Signal.list["KILL"] ? "killed" : "crash" }
      end
    end

    # The other end of run_apart.
    def serve(stdin, stdout)
      File.write(OOM_SCORE, "1000") if File.exist?(OOM_SCORE)
      source, limits, *call = JSON.parse(stdin.gets, symbolize_names: true)
      answer = within(source, **limits) { |vm| vm.call(*call, stdin.read) }
      stdout.puts JSON.generate(answer.except(:json)), answer[:json]
    end

    private
      # Ruby without gems starts in a few hundredths of a second.
      def command
        [
          RbConfig.ruby, "--disable-gems", "-EUTF-8", *Gem.loaded_specs.fetch("quickjs").full_require_paths.map { "-I#{it}" },
          "-rjson", "-rquickjs", "-r#{__FILE__}", "-e", PROGRAM
        ]
      end

      def within(source, **limits)
        vm = Quickjs::VM.new(**limits)
        SCRIPTS[source].run(on: vm)
        json = yield vm

        { json:, refused: vm.memory_usage[:alloc_refusals].positive? }
      rescue Quickjs::InterruptedError
        { fault: "time" }
      rescue Quickjs::RuntimeError => error
        { fault: vm&.memory_poisoned? ? "memory" : error.class.name.split("::").last }
      ensure
        vm&.dispose!
      end
  end
end
