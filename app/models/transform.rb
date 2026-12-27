# Runs the transform of a connection, a flow of steps, on the envelope of an event, in QuickJS, with the same files that
# the editor loads in the browser: core.js, rich_text.js and edges.js in app/javascript/transform. Each run has a VM of its
# own with a time limit, a memory limit, and a new nonce for the markup of the destination, whose kind says what the
# transform may send. A large event runs in a process of its own, see Transform::Engine.
module Transform
  extend self

  # `found` says of each field that the run looked for whether the event had it, { "body.sender.login" => true }, see LostField.
  Sent = Data.define(:payload, :found) { def initialize(payload:, found: nil) = super }
  Skipped = Data.define(:reason, :found) { def initialize(reason:, found: nil) = super }
  Failed = Data.define(:message, :found) { def initialize(message:, found: nil) = super }
  TooLarge = Class.new(Failed) # whatever the transform is

  MAX_SIZE = 64.kilobytes
  LIMITS = { timeout_msec: 1_000, memory_limit: 32.megabytes }
  LARGE_EVENT = 1.megabyte # an event takes several times its size, so a larger one can reach the memory limit
  # A larger event gets a process of its own with more of both, one at a time, see LargeDeliveryJob.
  LARGE_EVENT_LIMITS = { timeout_msec: 10_000, memory_limit: 512.megabytes }
  # Of the body as postie keeps it, which can be longer than the webhook: a text or a form becomes JSON, where a quote, a
  # newline or a %22 takes up to twice its bytes. Only a text of other control characters takes more.
  LARGEST_EVENT = 2 * Webhook::MAX_BODY_SIZE + 1.kilobyte
  TOO_LARGE = "The event is too large to transform."
  OUT_OF_MEMORY = "The transform stopped because the server ran out of memory."

  # What a flow that sends the body of the event as it is has in its Send. An endpoint gets that body as it came.
  AS_IT_CAME = { "body" => [ { "t" => "value", "value" => { "path" => "body", "fns" => [] } } ] }

  def self.script(name) = Rails.root.join("app/javascript/transform/#{name}.js").read

  SOURCE = [ script("core"), script("rich_text"), script("edges"), <<~JS ].join(";\n")
    function postieRun(kind, transform, nonce, input) {
      const flow = JSON.parse(transform), found = {}
      const result = PostieEdges.deliver(kind, flow, JSON.parse(input), nonce, { found, size: input.length })
      const { status, payload, message } = result
      const reason = status === "skip" ? PostieCore.whyNothing(flow, result, true) : undefined
      return JSON.stringify({ status, payload, message, reason, found })
    }
    function postieFieldsIn(transform) {
      return JSON.stringify([ ...PostieCore.fieldsIn(JSON.parse(transform)).values() ])
    }
    function postieValidate(kind, transform) {
      const fault = PostieEdges.validate(kind, JSON.parse(transform))
      return JSON.stringify(fault && fault.message)
    }
    function postieStarter(kind, sourceKind) {
      return JSON.stringify(PostieEdges.starter(kind, PostieEdges.sources[sourceKind]))
    }
  JS

  # For the page on which a person changes a flow, which shows what it does with many events at once.
  PREVIEW_SOURCE = [ SOURCE, script("preview"), <<~JS ].join(";\n")
    function postiePreview(...given) {
      return JSON.stringify(PostiePreview.preview(...given))
    }
    function postieValuesIn(...given) {
      return JSON.stringify(PostiePreview.valuesIn(...given))
    }
  JS
  PREVIEW_LIMITS = { timeout_msec: 2_000, memory_limit: 256.megabytes }

  NULL = /(?<!\\)(?:\\\\)*\\u0000/ # in JSON, and not the text \u0000 that a person can type

  UNREADABLE = "The transform gave a result that postie cannot read."

  class Fault < StandardError; end

  # The editor sends a transform as JSON text. Other text stays text, and validate says what is wrong with it.
  def parse(transform)
    transform.is_a?(String) ? JSON.parse(transform) : transform
  rescue JSON::ParserError
    transform
  end

  # Whether an event whose body has so many bytes is large. The job that delivers it and its transform both ask.
  def large?(bytes) = bytes > LARGE_EVENT

  # The outcome for an event. A flow that sends the body as it is to an endpoint sends the body as it came, without a run.
  def run_event(transform, event, kind)
    bytes = event.body.bytesize

    too_large(bytes) || as_it_came(transform, event.body, kind) || run(transform, event.envelope_json, kind, large: large?(bytes))
  end

  # The outcome for an envelope, which can come as its JSON.
  def run(transform, envelope, kind, large: false)
    envelope = envelope.to_json unless envelope.is_a?(String)
    result = evaluate("postieRun", kind, json_of(transform), SecureRandom.hex(8), envelope, large:)
    found = result["found"]

    case result["status"]
    when "send" then Sent.new(payload: result["payload"], found:)
    when "skip" then Skipped.new(reason: result["reason"].to_s.truncate(500), found:)
    else Failed.new(message: result["message"].to_s.truncate(500), found:)
    end
  rescue Fault => fault
    Failed.new(fault.message)
  end

  # What a flow does with these envelopes in JSON, and all about one of them. See preview.js.
  def preview(transform, kind, envelopes, selected_id: nil, fields: [], rules: [])
    evaluate_preview("postiePreview", kind, json_of(transform), envelopes, selected_id, fields, rules, SecureRandom.hex(8))
  end

  # What each of these fields has in each of these envelopes, without the formats of a destination.
  def values_in(envelopes, fields)
    evaluate_preview("postieValuesIn", envelopes, fields)
  end

  # The outcome for an event whose body has so many bytes, when it is too large to transform, or nil.
  def too_large(bytes)
    if bytes > LARGEST_EVENT
      TooLarge.new("#{TOO_LARGE} It has #{size_of bytes}, and a transform takes up to #{size_of LARGEST_EVENT}.")
    end
  end

  # Why a transform cannot run, or nil.
  def validate(transform, kind)
    evaluate("postieValidate", kind, json_of(transform))
  rescue Fault => fault
    fault.message
  end

  # The first flow of a new connection to a destination of this kind: for events that look like source_kind, or for any.
  def starter(kind, source_kind = nil)
    key = [ kind, source_kind || "generic" ]
    ((@starters ||= {})[key] ||= evaluate("postieStarter", *key)).deep_dup
  end

  # The fields that a flow reads, as a run names them in `found`.
  def fields_in(transform)
    evaluate("postieFieldsIn", json_of(transform))
  end

  private
    # For a valid flow of one Send whose body is the body of the event, with no format, and a body that is an object or a list.
    # The flow would write the same JSON, but in its own way: without spaces, with 1.0 as 1, with one of two keys of the same
    # name, and with a large integer rounded.
    def as_it_came(transform, body, kind)
      steps = transform["steps"] if transform.is_a?(Hash)
      fields = steps.sole["fields"] if steps.is_a?(Array) && steps.one? && steps.sole.is_a?(Hash) && steps.sole["type"] == "send"

      Sent.new(payload: { "body" => body }) if kind == "http" && fields == AS_IT_CAME && body.match?(/\A\s*[\[{]/) && validate(transform, kind).nil?
    end

    # As the editor writes and measures it. to_json would count a < as the 6 bytes of \u003c.
    def json_of(transform)
      JSON.generate(transform.as_json).tap do |json|
        raise Fault, "The transform is larger than #{MAX_SIZE / 1.kilobyte} KB." if json.bytesize > MAX_SIZE
        raise Fault, "The transform has a null character, which postie cannot store." if json.match?(NULL)
      end
    end

    def evaluate_preview(*call)
      result_of Engine.run(PREVIEW_SOURCE, *call, **PREVIEW_LIMITS), PREVIEW_LIMITS
    end

    def evaluate(*call, large: false)
      if large
        result_of Engine.run_apart(SOURCE, *call, **LARGE_EVENT_LIMITS), LARGE_EVENT_LIMITS
      else
        result_of Engine.run(SOURCE, *call, **LIMITS), LIMITS
      end
    end

    # What the function gives, or a Fault that says in words why it gives nothing.
    def result_of(answer, limits)
      case answer
      in { fault: "time" } then raise Fault, "The transform took longer than #{(limits[:timeout_msec] / 1_000).seconds.inspect}."
      in { fault: "memory" } then raise Fault, needed_more(limits)
      in { fault: "killed" } then raise Fault, OUT_OF_MEMORY
      in { fault: "size" } then raise Fault, "The result of the transform is larger than #{size_of Engine::MAX_OUTPUT}."
      in { fault: } then raise Fault, "The transform failed inside postie (#{fault})."
      in { json:, refused: }
        result = JSON.parse(json)
        raise Fault, needed_more(limits) if refused && result.is_a?(Hash) && result["status"] == "error"

        result
      end
    rescue JSON::ParserError # its message quotes the result, and so the event
      raise Fault, UNREADABLE
    end

    def needed_more(limits)
      "#{"#{TOO_LARGE} " if limits == LARGE_EVENT_LIMITS}The transform needed more than #{size_of limits[:memory_limit]}."
    end

    def size_of(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes)
end
