# Runs JavaScript in QuickJS, each piece of code in a VM of its own with a time limit and a memory limit.
# It uses nothing of Rails, since Transform::Sandbox loads this file in a process without it.
module Transform
  class Engine
    def initialize(source:, time_limit:, memory_limit:)
      @source, @limits = source, { timeout_msec: time_limit, memory_limit: }
    end

    # The JSON text that the code gives, as { json: }, or why there is none, as { fault: }.
    #
    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not.
    def evaluate(code)
      vm = Quickjs::VM.new(**@limits)
      vm.eval_code(@source)
      { json: vm.eval_code(code) }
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
