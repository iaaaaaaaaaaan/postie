# Runs JavaScript in QuickJS, each piece of code in a VM of its own with a time limit and a memory limit.
# It uses nothing of Rails, since Transform::Sandbox loads this file in a process without it.
module Transform
  class Engine
    def initialize(source:, time_limit:, memory_limit:)
      @source, @limits = source, { timeout_msec: time_limit, memory_limit: }
    end

    # The JSON text that the code gives, as { json: }, or why there is none, as { fault: }. core.js catches the error
    # of memory that ran out, so refused: true says that the VM had no more to give.
    #
    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not.
    def evaluate(code)
      within { it.eval_code(code) }
    end

    # The same for one function, whose arguments go in as they are rather than as the text of code. Only a process of its own
    # calls this, where no other thread waits for Ruby's lock.
    def call(function, *arguments)
      within { it.call(function, *arguments) }
    end

    OOM_SCORE = "/proc/self/oom_score_adj" # of Linux, which ends the process with the highest first when memory runs out

    # The other end of Transform::Sandbox: one line of JSON for each piece of code, as soon as it ran, or for a large event,
    # what Transform::Lazy writes. When memory runs out, Linux ends this process before postie.
    def self.serve(input, output)
      File.write(OOM_SCORE, "1000") if File.exist?(OOM_SCORE)
      request = JSON.parse(input.gets, symbolize_names: true)
      engine = new(**request[:engine])
      return Lazy.serve(engine, request[:run], input, output) if request[:run]

      request[:codes].each do |code|
        output.puts JSON.generate(engine.evaluate(code))
        output.flush
      end
    end

    private
      def within
        vm = Quickjs::VM.new(**@limits).tap { it.eval_code(@source) }
        json = yield vm
        vm.memory_usage[:alloc_refusals].zero? ? { json: } : { json:, refused: true }
      rescue Quickjs::InterruptedError
        { fault: "time" }
      rescue Quickjs::RuntimeError => error
        { fault: vm&.memory_poisoned? ? "memory" : error.class.name.split("::").last }
      ensure
        vm&.dispose!
      end
  end
end
