# Runs JavaScript in QuickJS, each piece of code in a VM of its own with a time limit and a memory limit. A shared engine
# keeps its VM until a piece of code fails, which saves loading the source again. What one piece leaves there the next one
# finds, so no message that goes out comes from one.
# It uses nothing of Rails, since Transform::Sandbox loads this file in a process without it.
module Transform
  class Engine
    def initialize(source:, time_limit:, memory_limit:, shared: false)
      @source, @limits, @shared = source, { timeout_msec: time_limit, memory_limit: }, shared
    end

    # The JSON text that the code gives, as { json: }, or why there is none, as { fault: }. Code can catch the error of
    # memory that ran out, so refused: true says that the VM had no more to give.
    #
    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not.
    def evaluate(code)
      within { it.eval_code(code) }
    end

    # The same for one function, whose arguments go in as they are rather than as the text of code. JavaScript can call the
    # blocks of `functions` by their names. Only a process of its own calls this, where no other thread waits for Ruby's lock.
    def call(function, *arguments, functions: {})
      within(functions) { it.call(function, *arguments) }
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
      def within(functions = {})
        vm, @vm = @vm, nil
        vm ||= Quickjs::VM.new(**@limits).tap do |new_vm|
          functions.each { |name, block| new_vm.define_function(name, &block) }
          new_vm.eval_code(@source)
        end
        json = yield vm
        vm.memory_usage[:alloc_refusals].zero? ? { json: }.tap { vm, @vm = nil, vm if @shared && functions.empty? } : { json:, refused: true }
      rescue Quickjs::InterruptedError
        { fault: "time" }
      rescue Quickjs::RuntimeError => error
        { fault: vm&.memory_poisoned? ? "memory" : error.class.name.split("::").last }
      ensure
        vm&.dispose!
      end
  end
end
