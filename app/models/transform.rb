# Runs the transform of a connection on the envelope of an event, in QuickJS, with the same files that the
# editor loads in the browser: core.js, rich_text.js and edges.js in app/javascript/transform. Each run has a VM of its own
# with a time limit, a memory limit, and a new nonce for the markup of the destination, whose kind says
# what the transform may send.
#
# A transform is a flow of steps, or the body of a JavaScript function. Only the server runs the second, with
# code.js, and in a process of its own (Transform::Sandbox). A flow goes there only with a large event, or with an envelope
# that makes long code. A large event goes there as it is, and QuickJS gets only what the transform reads of it
# (Transform::Lazy).
module Transform
  extend self

  # `shown` is the text of the message in pieces, `cut` says that its end is missing, and `missing` why a mention stays plain
  # text, all for the editor.
  # `thread` is the value that a conversation is about. `line` is the message as one line of a bundle, for a run that
  # asks for it.
  Sent = Data.define(:payload, :logs, :thread, :shown, :cut, :missing, :line) do
    def initialize(payload:, logs: [], thread: nil, shown: nil, cut: nil, missing: [], line: nil) = super
  end
  Skipped = Data.define(:reason, :logs) { def initialize(reason:, logs: []) = super }
  Failed = Data.define(:message, :logs) { def initialize(message:, logs: []) = super }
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
  # Code that reads all of an event reads it faster whole, in QuickJS, than in parts. So it gets an event of up to this size
  # whole, and in parts when that needs more than LARGE_EVENT_MEMORY_LIMIT, as a larger event does.
  CODE_READS_WHOLE = 8.megabytes
  TOO_LARGE = "The event is too large to transform."
  OUT_OF_MEMORY = "The transform stopped because the server ran out of memory."

  # The kinds of destination that send the body as the transform writes it, uncut and without markup, as edges.js has them.
  UNCUT = %w[ http s3 sqs ]
  # Of those, the kinds to which a flow that sends the body of the event as it is sends it as it came. A queue takes 1 MiB of
  # the JSON that the flow writes, without spaces, so it gets that JSON.
  AS_IT_CAME_TO = %w[ http s3 ]
  AS_IT_CAME = { "body" => [ { "t" => "value", "value" => { "path" => "body", "fns" => [] } } ] }

  def self.script(name) = Rails.root.join("app/javascript/transform/#{name}.js").read

  SOURCE = [ script("core"), script("rich_text"), script("edges"), <<~JS ].join(";\n")
    function postieRun(kind, transform, input, nonce, people, lined) {
      const flow = JSON.parse(transform)
      const result = PostieEdges.deliver(kind, flow, JSON.parse(input), nonce, { people: JSON.parse(people) })
      const { status, payload, message, logs, thread, shown, cut, missing } = result
      const line = lined && status === "send" ? PostieEdges.line(kind, result) : undefined
      const reason = status === "skip" ? PostieCore.whyNothing(flow, result, true) : undefined
      return JSON.stringify({ status, payload, message, logs, thread, shown, cut, missing, line, reason })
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
  CODE = script("code")
  LAZY = [ CODE, script("lazy") ].join(";\n")
  READS = [ CODE, script("reads"), <<~JS ].join(";\n")
    function postieMissed(kind, transform, input, lost, moves, nonce, people) {
      return JSON.stringify(PostieReads.missed(kind, JSON.parse(transform), JSON.parse(input), JSON.parse(lost), JSON.parse(moves), nonce, JSON.parse(people)))
    }
    function postieCompare(kind, transform, earlier, input, old, lost, moves, nonce, people) {
      return JSON.stringify(PostieReads.compare(kind, JSON.parse(transform), JSON.parse(earlier), JSON.parse(input), JSON.parse(old), JSON.parse(lost), JSON.parse(moves), nonce, JSON.parse(people)))
    }
    function postieMove(transform, moves) {
      return JSON.stringify(PostieReads.move(JSON.parse(transform), JSON.parse(moves)))
    }
  JS

  NULL = /(?<!\\)(?:\\\\)*\\u0000/ # in JSON, and not the text \u0000 that code can have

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

  # The outcome for each event. A flow that sends the body as it is to a kind AS_IT_CAME_TO sends the body as it came,
  # without a run. A large? event runs by itself, with more memory, and with only what the transform reads of it in QuickJS.
  def run_events(transform, events, kind, line: false)
    outcomes = events.map { too_large(it.body.bytesize) || (Sent.new(payload: { "body" => it.body }) if as_it_came?(transform, kind, it.body)) }
    large, small = events.each_index.select { outcomes[it].nil? }.partition { large?(events[it].body.bytesize) }

    large.each { outcomes[it] = run(transform, events[it].envelope_json, kind, line:, large: true) }
    small.zip(run_all(transform, small.map { events[it].envelope }, kind, line:)) { |i, outcome| outcomes[i] = outcome } if small.any?
    outcomes
  end

  # The outcome for an envelope, which can come as its JSON. A large one comes as JSON, so that it is no tree of Ruby objects
  # while it waits for its transform.
  def run(transform, envelope, kind, line: false, large: false)
    large ? run_large(transform, envelope.is_a?(String) ? envelope : envelope.to_json, kind, line:) : run_all(transform, [ envelope ], kind, line:).sole
  end

  # The outcome of a transform for each envelope.
  def run_all(transform, envelopes, kind, line: false)
    json = json_of(transform)
    people = people_for(json)
    calls = envelopes.map { [ "postieRun", kind, json, it.is_a?(String) ? it : it.to_json, SecureRandom.hex(8), people, line ] }

    evaluate(calls, code: code?(transform)).map { |result| outcome_of(result) }
  rescue Fault => fault
    envelopes.map { Failed.new(fault.message) }
  end

  # The outcome for an event whose body has so many bytes, when it is too large to transform, or nil.
  def too_large(bytes)
    if bytes > LARGEST_EVENT
      TooLarge.new("#{TOO_LARGE} It has #{size_of bytes}, and a transform takes up to #{size_of LARGEST_EVENT}.")
    end
  end

  # Why a transform cannot run, or nil.
  def validate(transform, kind)
    read evaluate([ [ "postieValidate", kind, json_of(transform) ] ], code: code?(transform)).sole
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
  # and where they went, { path: new path }. Code runs several times for each.
  def missed(transform, cases, kind)
    json = json_of(transform)
    analyse cases.map { |envelope, lost, moves = {}| [ "postieMissed", kind, json, envelope.to_json, lost.to_json, moves.to_json, SecureRandom.hex(8), people_for(json) ] }, code: code?(transform)
  end

  # What the message does for each case, next to what another one, { kind:, transform: }, did for the same event in its old
  # shape. A case has in its second place whether the event has that shape. Gives what reads.js has for each, or nil.
  def compare(transform, earlier, cases, kind)
    json, other = json_of(transform), json_of(earlier)
    calls = cases.map { |envelope, old, lost, moves| [ "postieCompare", kind, json, other, envelope.to_json, old.to_json, lost.to_json, moves.to_json, SecureRandom.hex(8), people_for(json + other) ] }

    analyse(calls, code: [ transform, earlier[:transform] ].any? { code?(it) }).map { it&.symbolize_keys }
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
    def code?(transform)
      transform.is_a?(Hash) && transform["mode"] == "javascript"
    end

    # A valid flow of one Send whose body is the body of the event, with no format, no other field and no thread, and a body
    # that is an object or a list. The flow would write the same JSON, but in its own way: without spaces, with 1.0 as 1,
    # with one of two keys of the same name, and with a large integer rounded.
    def as_it_came?(transform, kind, body)
      steps = transform["steps"] if transform.is_a?(Hash) && transform["mode"] == "visual" && !transform.key?("thread")
      fields = steps.sole["fields"] if steps.is_a?(Array) && steps.one? && steps.sole.is_a?(Hash) && steps.sole["type"] == "send"

      kind.in?(AS_IT_CAME_TO) && fields.is_a?(Hash) && fields.reject { |_, parts| parts == [] } == AS_IT_CAME && body.match?(/\A\s*[\[{]/) &&
        validate(transform, kind).nil?
    end

    def run_large(transform, envelope, kind, line:)
      json = json_of(transform)
      run = { kind:, transform: json, nonce: SecureRandom.hex(8), people: people_for(json), line:, uncut: kind.in?(UNCUT) }

      if code?(transform) && envelope.bytesize <= CODE_READS_WHOLE
        whole = evaluate([ [ "postieRun", *run.values_at(:kind, :transform), envelope, *run.values_at(:nonce, :people, :line) ] ], code: true, memory_limit: LARGE_EVENT_MEMORY_LIMIT).sole
        return outcome_of(whole) unless whole[:memory_limit]
      end

      evaluated = Sandbox.new(source: "#{SOURCE};\n#{LAZY}", time_limit: TIME_LIMIT, memory_limit: LARGE_EVENT_MEMORY_LIMIT).run_large(envelope, **run)
      outcome_of(evaluated.merge(memory_limit: LARGE_EVENT_MEMORY_LIMIT, max_output: Sandbox::LARGE_MAX_OUTPUT))
    rescue Fault => fault
      Failed.new(fault.message)
    end

    # As the editor writes and measures it. to_json would count a < as the 6 bytes of \u003c.
    def json_of(transform)
      JSON.generate(transform.as_json).tap do |json|
        raise Fault, "The transform is larger than #{MAX_SIZE / 1.kilobyte} KB." if json.bytesize > MAX_SIZE
        raise Fault, "The transform has a null character, which postie cannot store." if json.match?(NULL)
      end
    end

    # Only a mention needs them.
    def people_for(json)
      json.include?("person") ? Handle.directory.to_json : "[]"
    end

    def analyse(calls, code:)
      evaluate(calls, code:, also: READS, time_limit: 10 * TIME_LIMIT, shared: true).map do |result|
        read result
      rescue Fault
        nil
      end
    end

    # Every argument goes into the code as a JSON string, which is also a JavaScript string. Long code goes to a process of
    # its own too, whatever memory it has. A fault of memory says how much there was.
    def evaluate(calls, code: false, also: (CODE if code), time_limit: TIME_LIMIT, shared: false, memory_limit: MEMORY_LIMIT)
      codes = calls.map { |function, *arguments| "#{function}(#{arguments.map(&:to_json).join(", ")})" }
      limits = { time_limit:, memory_limit:, shared: }

      if code || codes.any? { it.bytesize > LARGE_EVENT }
        Sandbox.new(source: "#{SOURCE};\n#{also}", **limits).evaluate_all(codes)
      else
        Engine.new(source: "#{SOURCE};\n#{also}", **limits).then { |engine| codes.map { engine.evaluate(it) } }
      end.map { it[:refused] || it[:fault].in?(%w[ memory crash ]) ? { **it, memory_limit: limits[:memory_limit] } : it }
    end

    def outcome_of(evaluated)
      result = read(evaluated)
      raise Fault, UNREADABLE unless result.is_a?(Hash) && (result["status"] != "send" || result["payload"].is_a?(Hash))

      logs = Array(result["logs"]).map(&:to_s)

      case result["status"]
      when "send" then Sent.new(payload: result["payload"], logs:, thread: result["thread"].to_s.presence, shown: result["shown"], cut: result["cut"], missing: Array(result["missing"]).map(&:to_s), line: result["line"])
      when "skip" then Skipped.new(reason: result["reason"].to_s.truncate(500), logs:)
      else Failed.new(message: evaluated[:refused] ? needed_more(evaluated[:memory_limit]) : result["message"].to_s.truncate(500), logs:)
      end
    rescue Fault => fault
      Failed.new(fault.message)
    end

    def read(evaluated)
      case evaluated
      in { json: } then JSON.parse(json)
      in { fault: "time" } then raise Fault, "The transform took longer than #{TIME_LIMIT} ms."
      in { fault: "memory", memory_limit: } then raise Fault, needed_more(memory_limit)
      in { fault: "crash", memory_limit: } then raise Fault, "#{too_large_for(memory_limit)}The transform ended without a result. It may need more than #{size_of memory_limit}."
      in { fault: "killed" } then raise Fault, OUT_OF_MEMORY
      in { fault: "size" } then raise Fault, "The results of the transform are larger than #{(evaluated[:max_output] || Sandbox::MAX_OUTPUT) / 1.megabyte} MB."
      in { fault: "unreached" } then raise Fault, "The transform stopped on another event, so postie did not run this one."
      in { fault: } then raise Fault, "The transform failed inside postie (#{fault})."
      end
    rescue JSON::ParserError, TypeError # the message of the first quotes the result, and so the event
      raise Fault, UNREADABLE
    end

    def needed_more(memory_limit) = "#{too_large_for(memory_limit)}The transform needed more than #{size_of memory_limit}."

    def too_large_for(memory_limit)
      "#{TOO_LARGE} " if memory_limit == LARGE_EVENT_MEMORY_LIMIT
    end

    def size_of(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes)
end
