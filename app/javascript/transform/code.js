// A transform that a person wrote in JavaScript: the body of a function that returns what to send, or null to
// skip. Only the server loads this file, in Transform::Sandbox, since the page lets no text run as code.
(function (root) {
  "use strict"

  const { text } = root.PostieCore
  const NAMES = [ "input", "body", "headers", "event", "source", "console" ]
  const LOG_LINES = 50, LOG_CHARS = 1000
  const LINES_BEFORE = 2 // that new Function writes before the code

  function compile(code, edge) {
    return new Function(...NAMES, ...(edge.helper ? [ edge.helper ] : []), code)
  }

  // What an error says, with its line in the code. Anything can be thrown. Code that lacks its end fails
  // after its last line.
  function said(error, code) {
    const message = error != null && error.message ? String(error.message) : error instanceof Error ? String(error) : text(error)
    const words = message.trim() ? message : `The code threw ${error == null ? error : "an empty text"}.`
    const at = /<input>:(\d+)/.exec(error != null && error.stack)
    return at ? `Line ${Math.min(at[1] - LINES_BEFORE, code.split("\n").length)}: ${words}` : words
  }

  function fault(transform, edge) {
    try { compile(transform.code, edge) } catch (e) { return { message: `The code does not parse. ${said(e, transform.code)}` } }
    return null
  }

  // What console.log shows of a value. Logging ends no code, whatever it gets.
  function shown(value) {
    try { return value == null ? String(value) : text(value) } catch { return "[no text]" }
  }

  // `replacer` goes to the JSON.stringify that copies the output, see lazy.js.
  function run(transform, input, edge, { replacer } = {}) {
    const bad = fault(transform, edge)
    if (bad) return { status: "error", message: bad.message }

    const logs = []
    const log = (...values) => {
      if (logs.length < LOG_LINES) logs.push(values.map(shown).join(" ").slice(0, LOG_CHARS))
    }
    const console = { log, info: log, warn: log, error: log, debug: log }
    try {
      const output = compile(transform.code, edge)(input, input.body, input.headers, input.event, input.source, console, edge.helpers)
      if (output == null) return { status: "skip", logs }
      if (typeof output === "object" && !Array.isArray(output)) return { status: "send", output: JSON.parse(JSON.stringify(output, replacer)), logs }
      return { status: "error", message: `Return an object such as ${edge.returns}, or null to skip. The code returned ${Array.isArray(output) ? "a list" : `a ${typeof output}`}.`, logs }
    } catch (e) {
      return { status: "error", message: said(e, transform.code), logs }
    }
  }

  root.PostieCode = { fault, run }
})(globalThis)
