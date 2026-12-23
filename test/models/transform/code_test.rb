require "test_helper"

class Transform::CodeTest < ActiveSupport::TestCase
  test "code returns what to send, and reads the parts of the event" do
    envelope = envelope_of({ "title" => "Hi", "items" => [ { "id" => 1 }, { "id" => 2 } ] }, headers: { "x-kind" => "a" })

    assert_equal Transform::Sent.new({ "body" => { "title" => "Hi", "ids" => [ 1, 2 ], "kind" => "a", "from" => "Hooks", "event" => 1, "same" => true } }),
      run_code("return { body: { title: body.title, ids: body.items.map((item) => item.id), kind: headers['x-kind'], from: source.name, event: event.id, same: input.body === body } }", envelope)
  end

  [ "return null", "body.id" ].each do |code|
    test "#{code.inspect} skips the event, and says so, also of a large one" do
      skipped = Transform::Skipped.new(reason: "The code returned nothing, so postie sent nothing.")

      assert_equal skipped, run_code(code)
      assert_equal skipped, run_code(code, large: true)
      stub_const(Transform, :CODE_READS_WHOLE, 0) { assert_equal skipped, run_code(code, large: true) }
    end
  end

  test "code for Slack gets its helpers, and the text of a webhook stays text" do
    code = "return { text: `${slack.mention('here')} ${slack.link(body.url, body.title)} ${body.title} <!channel>` }"

    assert_equal Transform::Sent.new({ "text" => "<!here> <https://example.com|&lt;!channel&gt;> &lt;!channel&gt; &lt;!channel&gt;" }),
      run_code(code, envelope_of({ "url" => "https://example.com", "title" => "<!channel>" }), "slack")
  end

  {
    "return [ 1 ]" => "Return an object such as { body }, or null to skip. The code returned a list.",
    "return 'a'" => "Return an object such as { body }, or null to skip. The code returned a string.",
    "return {" => "The code does not parse. Line 1: ",
    "const a = 1\nreturn body.missing.value" => "Line 2: cannot read property 'value' of undefined",
    "throw new Error('No amount')" => "Line 1: No amount",
    "throw 'No amount'" => "No amount",
    "throw null" => "The code threw null.",
    "throw undefined" => "The code threw undefined.",
    "throw ''" => "The code threw an empty text.",
    "throw new Error()" => "Line 1: Error",
    "return { body: 1n }" => "Do not know how to serialize a BigInt",
    "return { body: '' }" => "The body is empty.",
    "return { body: 1, query: 2 }" => "An endpoint takes a body, a method, a path and headers. Remove query.",
    "return { body: 1, method: 'GET' }" => "The method is POST, PUT, PATCH or DELETE.",
    "return { body: 1, path: 'https://example.com' }" => "The path goes under the endpoint URL, like /orders/42.",
    "return { body: 1, headers: [] }" => "Headers are an object of names and values."
  }.each do |code, message|
    test "#{code.inspect} fails in words" do
      outcome = run_code(code)

      assert_instance_of Transform::Failed, outcome
      assert_operator outcome.message, :start_with?, message
    end
  end

  test "the console of code comes back with its outcome, up to 50 lines" do
    assert_equal [ 'a {"b":1} undefined' ], run_code("console.log('a', { b: 1 }, undefined); return null").logs
    assert_equal [ "before" ], run_code("console.log('before'); throw new Error('a')").logs
    assert_equal [ 50, 1000 ], run_code("for (let i = 0; i < 100; i++) console.log('x'.repeat(5000)); return null").logs.then { [ it.size, it.first.size ] }
  end

  test "the console takes what has no text of its own, and the code goes on" do
    assert_equal Transform::Sent.new({ "body" => 1 }, [ "before [no text]" ]), run_code("const a = {}; a.a = a; console.log('before', a); return { body: 1 }")
  end

  test "code that does not parse is refused, and no transform of steps can hold code" do
    assert_nil Transform.validate(code("return { body }"), "http")
    assert_match(/\AThe code does not parse\. Line 2: /, Transform.validate(code("const a = 1\nreturn }"), "http"))
    assert_match(/\AA transform is /, Transform.validate({ "mode" => "javascript" }, "http"))
    assert_equal "The transform is larger than 64 KB.", Transform.validate(code("//#{"x" * 64.kilobytes}"), "http")
  end

  test "the size of a transform counts each character as the editor does" do
    assert_nil Transform.validate(code("//#{"<" * 60.kilobytes}"), "http")
  end

  test "a null character, which the database refuses, is refused in words, and code can still write one" do
    assert_equal "The transform has a null character, which postie cannot store.", Transform.validate(code("return { body } // \0"), "http")
    assert_nil Transform.validate(code('return { body: "\u0000", path: "\\\\u0000" }'), "http")
  end

  test "what code returns is in no error of its process, whose stderr is the log" do
    broken = "JSON.stringify = () => '\\ud800 a-secret'; return { body: 1 }"

    out, err = capture_subprocess_io { assert_instance_of Transform::Failed, run_code(broken) }

    assert_empty out + err
  end

  test "code that never ends stops, in and between the calls of the engine" do
    assert_equal Transform::Failed.new("The transform took longer than 100 ms."), run_code("while (true) {}")

    # One call of indexOf that QuickJS cannot interrupt, and that runs for minutes.
    search = "return { body: 'a'.repeat(8e6).indexOf('a'.repeat(4e6) + 'b') }"
    stub_const(Transform::Sandbox, :DEADLINE, 2) do
      outcomes = Timeout.timeout(6) { Transform.run_all(code("if (body.n === 2) #{search}\nreturn { body }"), [ 1, 2, 3 ].map { envelope_of({ "n" => it }) }, "http") }

      assert_equal [
        Transform::Sent.new({ "body" => { "n" => 1 } }),
        Transform::Failed.new("The transform took longer than 100 ms."),
        Transform::Failed.new("The transform stopped on another event, so postie did not run this one.")
      ], outcomes
    end
  end

  test "code that never ends while it is checked stops too" do
    stub_const(Transform::Sandbox, :DEADLINE, 1) do
      assert_equal "The transform took longer than 100 ms.", Timeout.timeout(4) { Transform.validate(code("}); 'a'.repeat(8e6).indexOf('a'.repeat(4e6) + 'b'); (function () {"), "http") }
    end
  end

  test "code that needs too much memory stops, also when it catches the error" do
    [ "return { body: 'x'.repeat(40_000_000) }", "try { 'x'.repeat(40_000_000) } catch (e) { throw new Error('No room') }" ].each do |code|
      assert_equal "The transform needed more than 32 MB.", run_code(code).message
    end
  end

  test "code for a large event has more memory, and an event that needs more than that is too large to transform" do
    code = "return { body: 'x'.repeat(40_000_000).length }"

    assert_equal "The transform needed more than 32 MB.", run_code(code).message
    assert_equal Transform::Sent.new({ "body" => 40_000_000 }), run_code(code, large: true)
    assert_equal "The event is too large to transform. The transform needed more than 64 MB.",
      run_code("return { body: 'x'.repeat(80_000_000).length }", large: true).message
  end

  test "code on a large event reads only what it reads, and a body of it that code did not change goes out as it is" do
    event = envelope_of({ "id" => "evt_1", "items" => Array.new(20_000) { { "sku" => "SKU-#{it}", "price" => 1.0 } } })
    sent = { "body" => { "id" => "evt_1", "count" => 20_000, "items" => event[:body]["items"].map { it.merge("price" => 1) } } }

    # On a busy machine, the time limit could stop a run before the limit of memory does.
    stub_const(Transform, :TIME_LIMIT, 60_000) do
      stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
        assert_equal "SKU-7 of 20000", run_code("return { text: `${body.items[7].sku} of ${body.items.length}` }", event, "slack", large: true).payload["text"]
        assert_equal sent, run_code("return { body: { id: body.id, count: body.items.length, items: body.items } }", event, large: true).payload
        assert_match(/\AThe event is too large to transform. The transform (needed more than 4 MB.|ended without a result. It may need more than 4 MB.)\z/,
          run_code("return { body: JSON.stringify(body).length }", event, large: true).message)
      end
      # Few items, since code that changes a list reads all of it, in parts.
      stub_const(Transform, :CODE_READS_WHOLE, 0) do
        changed = run_code("body.items[0].sku += '!'; return { body }", envelope_of({ "items" => event[:body]["items"].first(2_000) }), large: true)
        assert_equal [ "SKU-0!", "SKU-1999" ], changed.payload["body"]["items"].values_at(0, -1).pluck("sku")
      end
    end
  end

  test "code on a large event gets a long text only when it reads it" do
    # QuickJS keeps a text with a character outside Latin-1 in two bytes for each character.
    event = envelope_of({ "status" => "passed", "log" => "#{"step passed\n" * 250_000}✓" })

    stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
      assert_equal Transform::Sent.new({ "text" => "passed" }), run_code("return { text: body.status }", event, "slack", large: true)
      assert_equal Transform::Sent.new({ "body" => { "status" => "passed" } }), run_code("delete body.log; return { body }", event, large: true)
      assert_equal Transform::Sent.new({ "body" => { "status" => "passed", "log" => "cut" } }), run_code("body.log = 'cut'; return { body }", event, large: true)
      # The detection of a source reads into the body, which goes out as a reference.
      outcome = run_code("return { body }", event, large: true)
      assert outcome == Transform::Sent.new({ "body" => event[:body] }), outcome.try(:message) || "The body is not the event."
    end
  end

  test "code on a large event sends a long text that it returns unchanged as it is" do
    log = "step passed\n" * 125_000
    event = envelope_of({ "status" => "passed", "log" => log, "parts" => [ "short", log ] })

    stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) do
      outcomes = [ run_code("return { body: body.log }", event, large: true), run_code("return { body: body.parts[1] }", event, large: true),
        run_code("return { body }", envelope_of(log), large: true) ]
      outcomes.each { |outcome| assert outcome == Transform::Sent.new({ "body" => log }), outcome.try(:message) || "The body is not the log." }
    end
  end

  test "code on a large event that cuts a list by its length finds nothing past the cut, as on the event whole" do
    log = "step passed\n" * 6_000
    event = envelope_of({ "logs" => [ "short", log, log ], "steps" => Array.new(1_100) { it == 1_024 ? log : "step #{it}" } })
    codes = [ "body.logs.length = 1; return { body: { past: String(body.logs[2]) } }",
      "body.steps.length = 1; return { body: { past: String(body.steps[1024]) } }",
      "Object.defineProperty(body.logs, 'length', { value: 1 }); return { body: { past: String(body.logs[1]) } }",
      "body.logs.length = 1; return { body: { past: String(Object.getOwnPropertyDescriptor(body.logs, 2)) } }",
      "body.logs.length = 1; body.logs.length = 3; return { body: JSON.stringify(body.logs) }" ]

    stub_const(Transform, :CODE_READS_WHOLE, 0) do
      codes.each { assert run_code(it, event, large: true) == run_code(it, event), it }
    end
  end

  test "code that returns a large event with a list under events, which the detection of a source reads into, sends it as it is" do
    event = envelope_of({ "events" => Array.new(20_000) { { "sku" => "SKU-#{it}", "price" => 1.0 } } })
    sent = { "body" => { "events" => event[:body]["events"].map { it.merge("price" => 1) } } }

    # On a busy machine, the time limit could stop a run before it sends the event.
    stub_const(Transform, :TIME_LIMIT, 60_000) do
      stub_const(Transform, :CODE_READS_WHOLE, 0) do
        outcome = stub_const(Transform, :LARGE_EVENT_MEMORY_LIMIT, 4.megabytes) { run_code("return { body }", event, large: true) }
        assert_equal sent, outcome.try(:payload), outcome.try(:message)

        changed = run_code("body.events[0].sku += '!'; return { body }", envelope_of({ "events" => event[:body]["events"].first(2_000) }), large: true)
        assert_equal [ "SKU-0!", "SKU-1999" ], changed.payload["body"]["events"].values_at(0, -1).pluck("sku")
      end
    end
  end

  test "a transform that the server stopped when it ran out of memory says so" do
    stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", "$stdin.read; Process.kill(:KILL, Process.pid)" ]) do
      assert_equal Transform::Failed.new("The transform stopped because the server ran out of memory."), run_code("return { body }")
      assert_equal Transform::Failed.new("The transform stopped because the server ran out of memory."), Transform.run(Transform.starter("http"), envelope_of({}), "http", large: true)
    end
  end

  test "results that are too much together stop, so postie does not hold them all" do
    stub_const(Transform::Sandbox, :MAX_OUTPUT, 1.megabyte) do
      outcomes = Transform.run_all(code("return { body: 'x'.repeat(400_000) }"), Array.new(5) { envelope_of({}) }, "http")

      assert_equal [ 400_000, 400_000 ], outcomes.grep(Transform::Sent).map { it.payload["body"].size }
      assert_equal [ "The results of the transform are larger than 1 MB.", *[ "The transform stopped on another event, so postie did not run this one." ] * 2 ], outcomes.drop(2).map(&:message)
    end
  end

  test "a process that ends early is a failure in words, and the next event says why it did not run" do
    stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", '$stdin.read; puts %({"json":"null"}); exit 1' ]) do
      assert_equal [ "The transform gave a result that postie cannot read.", "The transform ended without a result. It may need more than 32 MB.", "The transform stopped on another event, so postie did not run this one." ],
        Transform.run_all(code("return null"), Array.new(3) { envelope_of({}) }, "http").map(&:message)
    end
  end

  test "when memory runs out, Linux ends the process of a transform before postie" do
    Tempfile.create do |score|
      stub_const(Transform::Engine, :OOM_SCORE, score.path) do
        Transform::Engine.serve(StringIO.new({ engine: { source: "", time_limit: 100, memory_limit: 1.megabyte }, codes: [ "1" ] }.to_json), StringIO.new)
      end

      assert_equal "1000", File.read(score.path)
    end
  end

  test "a flow of steps gets a process of its own too when its event is large or its envelope long" do
    stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", "exit 1" ]) do
      small, long, large = [ [ 1.kilobyte, false ], [ 2.megabytes, false ], [ 1.kilobyte, true ] ].map do |size, large|
        Transform.run(Transform.starter("http"), envelope_of("x" * size), "http", large:)
      end

      assert_instance_of Transform::Sent, small
      assert_match(/\AThe transform ended without a result/, long.message)
      assert_match(/\AThe event is too large to transform. The transform ended without a result/, large.message)
    end
    assert_instance_of Transform::Sent, Transform.run(Transform.starter("http"), envelope_of("x" * 2.megabytes), "http", large: true)
  end

  test "code can reach nothing of postie: no process, no files, no environment and no network" do
    names = %w[ process require fetch XMLHttpRequest std os Ruby ENV setTimeout ]

    assert_equal [ "undefined" ], run_code("return { body: [ #{names.map { "typeof #{it}" }.join(", ")} ] }").payload["body"].uniq
  end

  test "code that breaks the functions around it cannot send what postie does not send" do
    broken = "JSON.stringify = () => '[1]'; return { body: 1 }"

    assert_equal Transform::Failed.new("The transform gave a result that postie cannot read."), run_code(broken)
  end

  test "the flow of steps never runs in the process that code needs, and code never outside it" do
    stub_const(Transform, :CODE, "throw new Error()") do
      assert_instance_of Transform::Sent, Transform.run(Transform.starter("http"), envelope_of({ "a" => 1 }), "http")
      assert_instance_of Transform::Failed, run_code("return { body }")
    end
  end

  private
    def code(text) = { "mode" => "javascript", "code" => text }
    def run_code(text, envelope = envelope_of({}), kind = "http", large: false) = Transform.run(code(text), envelope, kind, large:)

    def envelope_of(body, headers: {})
      { body:, headers:, event: { id: 1, url: "https://postie.example.com/events/1", received_at: "2026-12-11T09:37:00.000Z" }, source: { name: "Hooks" } }
    end
end
