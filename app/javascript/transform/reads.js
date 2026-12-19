// Which fields a transform misses in an event, which only the server asks, and the same transform with those fields read
// from another place. The server does not load this file for a delivery.
//
// A path has a * for any item of a list. A lost field is one that the events had and no longer have, with the value
// that it had last. `missed` gives { path: how }, and how is "text" when the message has a blank there, "rule" when a
// rule compares it, or "thread" when it decides which messages belong together. A transform that is ready for the
// field to be missing does not miss it: a rule that asks whether it is there, a text to use when it is empty.
(function (root) {
  "use strict"

  const { read, segments, text } = root.PostieCore
  const isObject = (value) => value != null && typeof value === "object" && !Array.isArray(value)
  const norm = (path) => segments(path).map((key) => (/^\d+$/.test(key) ? "*" : key)).join(".")
  const isCode = (transform) => transform.mode === "javascript"

  function missed(kind, transform, input, lost, nonce, people) {
    const edge = root.PostieEdges.edge(kind, nonce, people)
    const now = isCode(transform) ? root.PostieCode.run(transform, input, edge) : root.PostieEdges.deliver(kind, transform, input, nonce, { people })
    const found = isCode(transform) ? missedByCode(transform, input, now, lost, edge) : missedByFlow(transform, now, lost)
    const thread = norm(transform.thread)
    if (now.status === "send" && thread in lost && !found[thread]) found[thread] = "thread"
    return found
  }

  // ---------- a flow ----------

  // Calls fn(value, at, how) for every value of a flow. `at` is the path of the item that the value is read from, or "".
  function forValues(flow, fn) {
    const value = (v, at, how, key) => {
      fn(v, at, how, key)
      for (const f of v.fns) for (const arg of Object.values(f)) if (isObject(arg)) value(arg, at, how, key)
    }
    const parts = (list, at, key) => {
      for (const part of list) {
        if (part.t === "value") value(part.value, at, "text", key)
        if (part.t !== "each") continue
        const items = `${at && `${at}.`}${part.list.path}.*` // before fn can move the list
        value(part.list, at, "text", key)
        parts(part.parts, items, key)
      }
    }
    const rules = (owner) => (owner.rules || []).forEach((rule, k) => value(rule.value, "", /^is (not )?empty$/.test(rule.op) ? "question" : "rule", `${owner.id}.r${k}`))
    const steps = (list) => {
      for (const step of list) {
        rules(step)
        for (const c of step.cases || []) { rules(c); steps(c.steps) }
        steps(step.otherwise || [])
        for (const field of Object.values(step.fields || {})) parts(field, "", step.id)
      }
    }
    steps(flow.steps)
  }

  const pathOf = (v, at) => norm([ at, v.path ].filter((path) => path !== "").join("."))

  // Only what this event reached counts, since a Route can send it past the Send that reads the field.
  function missedByFlow(flow, { trace }, lost) {
    const found = {}
    forValues(flow, (v, at, how, key) => {
      const path = pathOf(v, at)
      const reached = how === "text" ? trace.steps[key]?.reached : key in trace.rules
      if (path in lost && reached && how !== "question" && !v.fns.some((f) => f.fn === "fallback") && found[path] !== "text") found[path] = how
    })
    return found
  }

  // ---------- code ----------
  // Nobody can tell from the code of a person what it reads, so it runs on the event as it came, and again with a lost
  // field put back. The message misses the field when that only fills a hole. Code that fails on the event as it came
  // runs with every field put back but one, since it can need several.

  const MOST = 12 // fields to try
  const HOLES = [ "", "undefined", "null", "NaN" ]
  const copy = (value) => JSON.parse(JSON.stringify(value))

  function missedByCode(transform, input, now, lost, edge) {
    const run = (event) => root.PostieCode.run(transform, event, edge)
    const paths = Object.keys(lost).sort()
    const named = paths.filter((path) => new RegExp(`(?<![\\w$])${escaped(segments(path).at(-1))}(?![\\w$])`).test(transform.code)).slice(0, MOST)
    const whole = paths.reduce((event, path) => put(event, path, lost[path]), input)
    const full = run(whole)
    const fails = now.status === "error" && full.status !== "error"

    const how = (path) => {
      const value = lost[path]
      if (fails) {
        const without = run(put(whole, path, undefined))
        return (without.status === "error" || hole(full, without, value)) && "text"
      }
      const filled = run(put(input, path, value))
      if (hole(filled, now, value)) return "text"
      if (filled.status !== "send" || now.status !== "skip") return null
      return run(put(input, path, another(value))).status === "skip" && "rule" // it compares the value, and does not only ask for it
    }
    const found = Object.fromEntries(named.map((path) => [ path, how(path) ]).filter(([ , use ]) => use))
    for (const path of Object.keys(found)) if (Object.keys(found).some((inner) => inner.startsWith(`${path}.`))) delete found[path]
    return found
  }

  // A different value of the same type.
  function another(value) {
    if (Array.isArray(value)) return value.map(another)
    if (isObject(value)) return Object.fromEntries(Object.entries(value).map(([ key, inner ]) => [ key, another(inner) ]))
    return typeof value === "boolean" ? !value : typeof value === "number" ? -1 : "postie"
  }

  // The event with a value where the path leads, in every item for a *, or without what is there.
  function put(event, path, value) {
    const into = (target, [ key, ...rest ]) => {
      if (key === "*") for (const inner of Object.keys(target)) into(target[inner], rest)
      else if (!rest.length) {
        if (value === undefined) delete target[key]
        else target[key] = copy(value)
      } else {
        if (target[key] == null || typeof target[key] !== "object") target[key] = {}
        into(target[key], rest)
      }
    }
    const changed = copy(event)
    into(changed, segments(path))
    return changed
  }

  // Whether the output of `without` is that of `full` with nothing but this value cut out.
  function hole(full, without, value) {
    if (full.status !== "send" || without.status !== "send") return false
    const empty = Object.fromEntries(Object.keys(full.output).map((field) => [ field, "" ])) // JSON has no undefined
    const a = JSON.stringify(full.output), b = JSON.stringify({ ...empty, ...without.output }), shown = JSON.stringify(text(value)).slice(1, -1)
    if (a === b) return false
    if (shown && HOLES.some((gap) => a.split(shown).join(gap) === b)) return true

    let start = 0, end = 0
    while (start < a.length && a[start] === b[start]) start++
    while (end < Math.min(a.length, b.length) - start && a.at(-1 - end) === b.at(-1 - end)) end++
    const bare = (s) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "")
    return HOLES.includes(b.slice(start, b.length - end)) && bare(shown).includes(bare(a.slice(start, a.length - end)))
  }

  // ---------- another place ----------

  // The transform with each field of moves, { from: to }, read from its new place. What it cannot change stays.
  function move(transform, moves) {
    const moved = copy(transform)
    if (moves[norm(moved.thread)]) moved.thread = filled(moves[norm(moved.thread)], moved.thread)
    if (isCode(moved)) {
      for (const from of Object.keys(moves).sort((a, b) => b.length - a.length)) moved.code = moveInCode(moved.code, segments(from), segments(moves[from]))
    } else {
      forValues(moved, (v, at) => {
        const to = moves[pathOf(v, at)]
        if (!to) return
        const items = moves[norm(at).replace(/\.\*$/, "")] // the list of the item can move as well
        const under = at && `${items ? `${items}.*` : norm(at)}.`
        if (to.startsWith(under)) v.path = filled(to.slice(under.length), v.path)
      })
    }
    return moved
  }

  // The numbers of the old path in place of the * of the new one, or the first item where the old path has none.
  function filled(to, from) {
    const numbers = segments(from).filter((key) => /^\d+$/.test(key))
    return segments(to).map((key) => (key === "*" ? numbers.shift() || "0" : key)).join(".")
  }

  const NAME = /^[A-Za-z_$][\w$]*$/
  const escaped = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")

  // Only where the code writes out the whole path from body or headers, or the path of the object around it.
  function moveInCode(code, [ root, ...keys ], [ to, ...next ]) {
    if (!keys.length || keys.includes("*")) return code
    const helper = (from, path) => `read(${from}, ${JSON.stringify(path.join("."))})` // as codegen.js writes an odd key
    if (code.includes(helper(root, keys))) return code.split(helper(root, keys)).join(helper(to, next))

    const key = (k) => `(?:\\s*\\??\\.\\s*${escaped(k)}(?![\\w$])|\\s*(?:\\?\\.)?\\[\\s*(?:"${escaped(k)}"|'${escaped(k)}')\\s*\\])`
    const pattern = new RegExp(`(?<![\\w$.])${root}${keys.map(key).join("")}`, "g")
    const moved = code.replace(pattern, (found) => {
      const dot = found.includes("?.") || next.length !== keys.length ? "?." : ""
      return to + next.map((k) => (k === "*" ? `${dot}[0]` : NAME.test(k) ? `${dot || "."}${k}` : `${dot}[${JSON.stringify(k)}]`)).join("")
    })
    if (moved !== code || keys.at(-1) !== next.at(-1)) return moved
    return moveInCode(code, [ root, ...keys.slice(0, -1) ], [ to, ...next.slice(0, -1) ])
  }

  root.PostieReads = { missed, move }
})(globalThis)
