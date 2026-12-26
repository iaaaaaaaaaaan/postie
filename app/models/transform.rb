# Runs the transform of a connection, a flow of steps, on the envelope of an event, in QuickJS, with the same files that
# the editor loads in the browser: core.js, rich_text.js and edges.js in app/javascript/transform. Each run has a VM of its
# own with a time limit, a memory limit, and a new nonce for the markup of the destination, whose kind says what the
# transform may send.
#
# A large event, or an envelope that makes long code, goes to a process of its own (Transform::Sandbox). A large event goes
# there as it is, and QuickJS gets only what the flow reads of it (Transform::Lazy).
module Transform
  extend self

  # `shown` is the text of the message in pieces, and `cut` says that its end is missing, both for the editor. `line` is the
  # message as one line of a bundle, for a run that asks for it.
  Sent = Data.define(:payload, :shown, :cut, :line) do
    def initialize(payload:, shown: nil, cut: nil, line: nil) = super
  end
  Skipped = Data.define(:reason)
  Failed = Data.define(:message)
  TooLarge = Class.new(Failed) # whatever the transform is

  TIME_LIMIT = 100 # milliseconds, once to load the files and once to run the transform
  MEMORY_LIMIT = 32.megabytes
  MAX_SIZE = 64.kilobytes
  LISTED = 10 # lines of a bundle, at most, as in edges.js
  LARGE_EVENT = 1.megabyte # an event takes several times its size, so larger ones can reach MEMORY_LIMIT
  # A larger event gets a process of its own with more memory, one at a time, see LargeDeliveryJob.
  LARGE_EVENT_MEMORY_LIMIT = 64.megabytes
  # Of the body as postie keeps it, which can be longer than the webhook: a text or a form becomes JSON, where a quote, a
  # newline or a %22 takes up to twice its bytes. Only a text of other control characters takes more.
  LARGEST_EVENT = 2 * Webhook::MAX_BODY_SIZE + 1.kilobyte
  TOO_LARGE = "The event is too large to transform."
  OUT_OF_MEMORY = "The transform stopped because the server ran out of memory."

  # The kind of destination that gets the body as the transform writes it, uncut and without markup, as edges.js has it. A flow
  # that sends the body of the event as it is sends it there as it came.
  UNCUT = "http"
  AS_IT_CAME = { "body" => [ { "t" => "value", "value" => { "path" => "body", "fns" => [] } } ] }

  def self.script(name) = Rails.root.join("app/javascript/transform/#{name}.js").read

  SOURCE = [ script("core"), script("rich_text"), script("edges"), <<~JS ].join(";\n")
    function postieRun(kind, transform, input, nonce, lined) {
      const flow = JSON.parse(transform)
      const result = PostieEdges.deliver(kind, flow, JSON.parse(input), nonce)
      const { status, payload, message, shown, cut } = result
      const line = lined && status === "send" ? PostieEdges.line(kind, result) : undefined
      const reason = status === "skip" ? PostieCore.whyNothing(flow, result, true) : undefined
      return JSON.stringify({ status, payload, message, shown, cut, line, reason })
    }
    function postieValidate(kind, transform) {
      const fault = PostieEdges.validate(kind, JSON.parse(transform))
      return JSON.stringify(fault && fault.message)
    }
    function postieSourceKind(input) {
      const source = PostieEdges.sourceOf(JSON.parse(input))
      return JSON.stringify(Object.keys(PostieEdges.sources).find((key) => PostieEdges.sources[key] === source))
    }
    function postieStarter(kind, sourceKind) {
      return JSON.stringify(PostieEdges.starter(kind, PostieEdges.sources[sourceKind]))
    }
    function postieBundles(kind) {
      return JSON.stringify(!PostieEdges.destinations[kind].bundle.cannot)
    }
    function postieBundle(kind, lines, about) {
      return JSON.stringify(PostieEdges.bundle(kind, JSON.parse(lines), JSON.parse(about)).payload)
    }
  JS
  READS = [ script("reads"), <<~JS ].join(";\n")
    function postieMissed(kind, transform, input, lost, moves, nonce) {
      return JSON.stringify(PostieReads.missed(kind, JSON.parse(transform), JSON.parse(input), JSON.parse(lost), JSON.parse(moves), nonce))
    }
    function postieCompare(kind, transform, earlier, input, old, lost, moves, nonce) {
      return JSON.stringify(PostieReads.compare(kind, JSON.parse(transform), JSON.parse(earlier), JSON.parse(input), JSON.parse(old), JSON.parse(lost), JSON.parse(moves), nonce))
    }
    function postieMove(transform, moves) {
      return JSON.stringify(PostieReads.move(JSON.parse(transform), JSON.parse(moves)))
    }
  JS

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
  # A large? event has more memory, and only what the flow reads of it is in QuickJS.
  def run_event(transform, event, kind, line: false)
    bytes = event.body.bytesize
    large = large?(bytes)

    too_large(bytes) || as_it_came(transform, event.body, kind) || run(transform, large ? event.envelope_json : event.envelope, kind, line:, large:)
  end

  # The outcome for an envelope, which can come as its JSON. A large one comes as JSON, so that it is no tree of Ruby objects
  # while it waits for its transform.
  def run(transform, envelope, kind, line: false, large: false)
    flow, nonce = json_of(transform), SecureRandom.hex(8)
    envelope = envelope.to_json unless envelope.is_a?(String)

    outcome_of large ? run_large(envelope, kind:, transform: flow, nonce:, line:) : evaluate([ [ "postieRun", kind, flow, envelope, nonce, line ] ]).sole
  rescue Fault => fault
    Failed.new(fault.message)
  end

  # The outcome for an event whose body has so many bytes, when it is too large to transform, or nil.
  def too_large(bytes)
    if bytes > LARGEST_EVENT
      TooLarge.new("#{TOO_LARGE} It has #{size_of bytes}, and a transform takes up to #{size_of LARGEST_EVENT}.")
    end
  end

  # Why a transform cannot run, or nil.
  def validate(transform, kind)
    read evaluate([ [ "postieValidate", kind, json_of(transform) ] ]).sole
  rescue Fault => fault
    fault.message
  end

  # The first flow of a new connection to a destination of this kind: for events that look like source_kind, or for any.
  def starter(kind, source_kind = nil)
    key = [ kind, source_kind || "generic" ]
    ((@starters ||= {})[key] ||= read(evaluate([ [ "postieStarter", *key ] ]).sole)).deep_dup
  end

  # The key of the Source::Kind that the editor sees in an event, from its envelope as JSON. Or nil, when a large one takes
  # too much memory.
  def source_kind(envelope_json)
    read evaluate([ [ "postieSourceKind", envelope_json ] ]).sole
  rescue Fault
    nil
  end

  # Which fields the message misses in each case, { path: how }, as reads.js has it, or nil when nobody can tell, because
  # the transform takes too long or too much memory. A case is an envelope, the fields that it lost, { path: last value },
  # and where they went, { path: new path }. The transform runs several times for each.
  def missed(transform, cases, kind)
    json = json_of(transform)
    analyse cases.map { |envelope, lost, moves = {}| [ "postieMissed", kind, json, envelope.to_json, lost.to_json, moves.to_json, SecureRandom.hex(8) ] }
  end

  # What the message does for each case, next to what another one, { kind:, transform: }, did for the same event in its old
  # shape. A case has in its second place whether the event has that shape. Gives what reads.js has for each, or nil.
  def compare(transform, earlier, cases, kind)
    json, other = json_of(transform), json_of(earlier)
    calls = cases.map { |envelope, old, lost, moves| [ "postieCompare", kind, json, other, envelope.to_json, old.to_json, lost.to_json, moves.to_json, SecureRandom.hex(8) ] }

    analyse(calls).map { it&.symbolize_keys }
  end

  # The transform with fields read from another place, { path: new path }, as far as postie can change it.
  def move(transform, moves)
    read evaluate([ [ "postieMove", json_of(transform), moves.to_json ] ], also: READS).sole
  rescue Fault
    transform
  end

  # Whether this kind of destination takes a burst of events as one message.
  def bundles?(kind)
    (@bundles ||= {}).fetch(kind) { @bundles[kind] = read(evaluate([ [ "postieBundles", kind ] ]).sole) }
  end

  # The payload of one message for events whose messages have these lines. Past the first ones it only counts them, and
  # mentions their people, so a burst of any size stays within the limits of one event.
  def bundle(lines, kind, source:, seconds:)
    lines = lines.each_with_index.map { |line, index| index < LISTED ? line : line.select { it["t"] == "mention" } }

    read evaluate([ [ "postieBundle", kind, lines.to_json, { source:, seconds: }.to_json ] ]).sole
  end

  private
    # For a valid flow of one Send whose body is the body of the event, with no format, and a body that is an object or a list.
    # The flow would write the same JSON, but in its own way: without spaces, with 1.0 as 1, with one of two keys of the same
    # name, and with a large integer rounded.
    def as_it_came(transform, body, kind)
      steps = transform["steps"] if transform.is_a?(Hash)
      fields = steps.sole["fields"] if steps.is_a?(Array) && steps.one? && steps.sole.is_a?(Hash) && steps.sole["type"] == "send"

      Sent.new(payload: { "body" => body }) if kind == UNCUT && fields == AS_IT_CAME && body.match?(/\A\s*[\[{]/) && validate(transform, kind).nil?
    end

    def run_large(envelope, kind:, **run)
      Sandbox.new(source: SOURCE, time_limit: TIME_LIMIT, memory_limit: LARGE_EVENT_MEMORY_LIMIT).run_large(envelope, kind:, uncut: kind == UNCUT, **run)
        .merge(memory_limit: LARGE_EVENT_MEMORY_LIMIT, max_output: Sandbox::LARGE_MAX_OUTPUT)
    end

    # As the editor writes and measures it. to_json would count a < as the 6 bytes of \u003c.
    def json_of(transform)
      JSON.generate(transform.as_json).tap do |json|
        raise Fault, "The transform is larger than #{MAX_SIZE / 1.kilobyte} KB." if json.bytesize > MAX_SIZE
        raise Fault, "The transform has a null character, which postie cannot store." if json.match?(NULL)
      end
    end

    def analyse(calls)
      evaluate(calls, also: READS, time_limit: 10 * TIME_LIMIT, shared: true).map do |result|
        read result
      rescue Fault
        nil
      end
    end

    # Every argument goes into the code as a JSON string, which is also a JavaScript string. Long code goes to a process of
    # its own too, whatever memory it has. A fault of memory says how much there was.
    def evaluate(calls, also: nil, time_limit: TIME_LIMIT, shared: false)
      codes = calls.map { |function, *arguments| "#{function}(#{arguments.map(&:to_json).join(", ")})" }
      engine = { source: "#{SOURCE};\n#{also}", time_limit:, memory_limit: MEMORY_LIMIT, shared: }

      if codes.any? { it.bytesize > LARGE_EVENT }
        Sandbox.new(**engine).evaluate_all(codes)
      else
        Engine.new(**engine).then { |vm| codes.map { vm.evaluate(it) } }
      end.map { it[:refused] || it[:fault].in?(%w[ memory crash ]) ? { **it, memory_limit: MEMORY_LIMIT } : it }
    end

    def outcome_of(evaluated)
      result = read(evaluated)

      case result["status"]
      when "send" then Sent.new(payload: result["payload"], shown: result["shown"], cut: result["cut"], line: result["line"])
      when "skip" then Skipped.new(reason: result["reason"].to_s.truncate(500))
      else Failed.new(message: evaluated[:refused] ? needed_more(evaluated[:memory_limit]) : result["message"].to_s.truncate(500))
      end
    end

    def read(evaluated)
      case evaluated
      in { json: } then JSON.parse(json)
      in { fault: "time" } then raise Fault, "The transform took longer than #{TIME_LIMIT} ms."
      in { fault: "memory", memory_limit: } then raise Fault, needed_more(memory_limit)
      in { fault: "crash", memory_limit: } then raise Fault, "#{too_large_for(memory_limit)}The transform ended without a result. It may need more than #{size_of memory_limit}."
      in { fault: "killed" } then raise Fault, OUT_OF_MEMORY
      in { fault: "size" } then raise Fault, "The results of the transform are larger than #{(evaluated[:max_output] || Sandbox::MAX_OUTPUT) / 1.megabyte} MB."
      in { fault: } then raise Fault, "The transform failed inside postie (#{fault})."
      end
    rescue JSON::ParserError # its message quotes the result, and so the event
      raise Fault, UNREADABLE
    end

    def needed_more(memory_limit) = "#{too_large_for(memory_limit)}The transform needed more than #{size_of memory_limit}."

    def too_large_for(memory_limit)
      "#{TOO_LARGE} " if memory_limit == LARGE_EVENT_MEMORY_LIMIT
    end

    def size_of(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes)
end
