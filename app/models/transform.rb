# Runs the flow of a connection on the envelope of an event, in QuickJS, with the same files that the
# editor runs in the browser: app/javascript/transform/core.js and edges.js. Each run has a VM of its
# own with a time limit, a memory limit, and a new nonce for the markup of the destination, whose kind
# says what the flow may send.
module Transform
  extend self

  Sent = Data.define(:payload)
  Skipped = Data.define
  Failed = Data.define(:message)

  TIME_LIMIT = 100 # milliseconds, once to load the files and once to run the flow
  MEMORY_LIMIT = 32.megabytes
  MAX_SIZE = 64.kilobytes

  SOURCE = [ *%w[ core edges ].map { Rails.root.join("app/javascript/transform/#{it}.js").read }, <<~JS ].join(";\n")
    function postieRun(kind, flow, input, nonce) {
      const result = PostieEdges.deliver(kind, JSON.parse(flow), JSON.parse(input), nonce)
      return JSON.stringify({ status: result.status, payload: result.payload, message: result.message })
    }
    function postieValidate(kind, flow) {
      const fault = PostieCore.validate(JSON.parse(flow), PostieEdges.edge(kind, ""))
      return JSON.stringify(fault && fault.message)
    }
    function postieStarter(kind) {
      return JSON.stringify(PostieEdges.starter(kind, PostieEdges.sources.generic))
    }
  JS

  class Fault < StandardError; end

  def run(flow, envelope, kind)
    result = evaluate("postieRun", kind, flow_json(flow), envelope.to_json, SecureRandom.hex(8))

    case result["status"]
    when "send" then Sent.new(result["payload"])
    when "skip" then Skipped.new
    else Failed.new(result["message"])
    end
  rescue Fault => fault
    Failed.new(fault.message)
  end

  # Why a flow cannot run, or nil.
  def validate(flow, kind)
    evaluate("postieValidate", kind, flow_json(flow))
  rescue Fault => fault
    fault.message
  end

  # The first flow of a new connection to a destination of this kind.
  def starter(kind)
    ((@starters ||= {})[kind] ||= evaluate("postieStarter", kind)).deep_dup
  end

  private
    def flow_json(flow)
      flow.to_json.tap { |json| raise Fault, "The flow is larger than #{MAX_SIZE / 1.kilobyte} KB." if json.bytesize > MAX_SIZE }
    end

    # vm.call would hold Ruby's lock while JavaScript runs, and eval_code does not, so every argument
    # goes into the code as a JSON string, which is also a JavaScript string.
    def evaluate(function, *arguments)
      vm = Quickjs::VM.new(timeout_msec: TIME_LIMIT, memory_limit: MEMORY_LIMIT)
      vm.eval_code(SOURCE)
      JSON.parse(vm.eval_code("#{function}(#{arguments.map(&:to_json).join(", ")})"))
    rescue Quickjs::InterruptedError
      raise Fault, "The transform took longer than #{TIME_LIMIT} ms."
    rescue Quickjs::RuntimeError => error
      raise Fault, vm&.memory_poisoned? ? "The transform needed more than #{MEMORY_LIMIT / 1.megabyte} MB." : "The transform failed inside postie (#{error.class.name.demodulize})."
    rescue JSON::ParserError # its message quotes the result, and so the event
      raise Fault, "The transform gave a result that postie cannot read."
    ensure
      vm&.dispose!
    end
end
