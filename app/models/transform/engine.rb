# Runs JavaScript in QuickJS, each piece of code in a VM of its own with a time limit and a memory limit. A shared engine
# keeps its VM until a piece of code fails, which saves loading the source again. What one piece leaves there the next one
# finds, so no message that goes out comes from one.
# It uses nothing of Rails, since Transform::Sandbox loads this file in a process without it.
module Transform
  class Engine
    def initialize(source:, time_limit:, memory_limit:, shared: false)
      @source, @limits, @shared = source, { timeout_msec: time_limit, memory_limit: }, shared
    end

    # The JSON text that the code gives, as { json: }, or why there is none, as { fault: }.
    #
    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not.
    def evaluate(code)
      vm, @vm = @vm, nil
      vm ||= Quickjs::VM.new(**@limits).tap { it.eval_code(@source) }
      { json: vm.eval_code(code) }.tap { vm, @vm = nil, vm if @shared }
    rescue Quickjs::InterruptedError
      { fault: "time" }
    rescue Quickjs::RuntimeError => error
      { fault: vm&.memory_poisoned? ? "memory" : error.class.name.split("::").last }
    ensure
      vm&.dispose!
    end

    # The other end of Transform::Sandbox: one line of JSON for each piece of code, as soon as it ran.
    def self.serve(input, output)
      request = JSON.parse(input.read, symbolize_names: true)
      engine = new(**request[:engine])

      request[:codes].each do |code|
        output.puts JSON.generate(engine.evaluate(code))
        output.flush
      end
    end
  end
end
