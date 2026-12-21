// What becomes of a message when the events change their shape, which only the server asks, and the same transform with
// fields read from another place. The server does not load this file for a delivery.
//
// A path has a * for any item of a list. A lost field is one that the events had and no longer have, with the value
// that it had last. A move says in which field its value is now, { from: to }. Both questions here compare two runs: one
// for an event as it is, and one for the same event in its other shape.
(function (root) {
  "use strict"

  const { segments, text } = root.PostieCore
  const { stringify } = JSON
  const isObject = (value) => value != null && typeof value === "object" && !Array.isArray(value)
  const norm = (path) => segments(path).map((key) => (/^\d+$/.test(key) ? "*" : key)).join(".")
  const isCode = (transform) => transform.mode === "javascript"
  const copy = (value) => JSON.parse(stringify(value))

  // Which of the lost fields the message misses in this event, as { path: how }:
  //
  //   text    it has a blank there, or fails
  //   rule    the field decides what it sends, or whether it sends anything, and it would have done something else
  //   unsure  the same, but only for some values, and nobody knows the one that this event would have had
  //   thread  the field decides which messages belong together
  //
  // A text to use when the field is empty, or words that the code leaves out with it, miss nothing.
  function missed(kind, transform, input, lost, moves, nonce, people) {
    const deliver = (event) => root.PostieEdges.deliver(kind, transform, event, nonce, { people })
    const whole = asBefore(input, lost, moves)
    const before = deliver(whole), now = deliver(input)
    if (before.status === "error") return {} // for a reason of its own

    // An event that fails or goes nowhere can miss several fields at once, so each is tried with the others put back.
    const sent = now.status === "send", base = sent ? input : whole
    const values = Object.fromEntries(Object.keys(lost).map((path) => [ path, valueAt(whole, path) ]))
    const sure = new Set(Object.keys(moves).filter((path) => has(input, moves[path])))
    const found = isCode(transform)
      ? missedByCode(transform, (event) => root.PostieCode.run(transform, event, root.PostieEdges.edge(kind, nonce, people, event)), base, values, sure)
      : missedByFlow(transform, deliver, base, values, sure, (sent ? now : before).trace)
    const thread = norm(transform.thread)
    if (sent && thread in lost && !found[thread]) found[thread] = "thread"
    // No field alone stops or starts the message, so all of them do.
    if (before.status !== now.status && !Object.keys(found).length) for (const path of outermost(Object.keys(lost))) found[path] = "rule"
    return found
  }

  // What the message does for an event of the new shape, next to what another one did for the same event in the old shape.
  // `old` says that the event has the old one. { now: status, before: status, same: payload and thread, blank: more blanks }
  //
  // A blank is what opened the alarm, measured on the same output: a hole where the value was, next to what the other
  // message made of the event while it had the field. So no message that postie counted as a blank is whole after a save
  // that still leaves one, however the code writes a value that is not there.
  function compare(kind, transform, earlier, input, old, lost, moves, nonce, people) {
    const [ was, is ] = old ? [ input, asNow(input, lost, moves) ] : [ asBefore(input, lost, moves), input ]
    const [ before, now ] = markingBlanks(() => [ [ earlier, was ], [ { kind, transform }, is ] ]
      .map(([ message, event ]) => root.PostieEdges.deliver(message.kind, message.transform, event, nonce, { people })))
    const sent = ({ payload, thread }) => stringify([ payload, thread ])
    const holes = before.status === "send" && now.status === "send" && hole(before.output, now.output, Object.keys(lost).map((path) => valueAt(was, path)))

    return { now: now.status, before: before.status, same: now.status === before.status && sent(now) === sent(before), blank: holes || blanks(now) > blanks(before) }
  }

  // The values that a flow reached and that are empty, or the words that code has for a value that is not there.
  function blanks({ status, trace, output }) {
    if (status !== "send") return 0
    return trace ? Object.values(trace.values).flat().filter((value) => value == null || value === "").length : marks(flat(Object.values(output)))
  }

  // ---------- an event in its other shape ----------

  const outerFirst = (paths) => [ ...paths ].sort((a, b) => a.length - b.length)
  const outermost = (paths) => paths.filter((path) => !paths.some((outer) => path.startsWith(`${outer}.`)))

  // The event as its sender would have sent it before: each lost field is back, with what is in its new place, or else
  // with what it had last.
  function asBefore(event, lost, moves) {
    return outerFirst(Object.keys(lost)).reduce((out, path) => (moves[path] && has(event, moves[path]) ? carry(event, moves[path], path, out) : put(out, path, lost[path])), event)
  }

  // An event from before as its sender would send it now: what moved is in its new place, and nothing is in the old ones.
  function asNow(event, lost, moves) {
    const paths = outerFirst(Object.keys(lost)), gone = paths.filter((path) => !moves[path])
    const left = gone.filter((path) => !paths.some((inner) => moves[inner] && inner.startsWith(`${path}.`))).reduce((out, path) => put(out, path, undefined), event)
    const moved = paths.filter((path) => moves[path]).reduce((out, path) => carry(left, path, moves[path], out), event)
    return paths.reduce((out, path) => put(out, path, undefined), moved)
  }

  // `into` with what `event` has at `from`, in the same item of a list.
  function carry(event, from, to, into) {
    return placesOf(event, segments(from)).reduce((out, place) => put(out, filled(to, place.join(".")), valueAt(event, place.join("."))), into)
  }

  // The places that a path with a * leads to in this event.
  function placesOf(value, [ key, ...rest ], place = []) {
    if (key === undefined) return [ place ]
    if (value == null || typeof value !== "object") return []
    return (key === "*" ? Object.keys(value) : [ key ]).filter((one) => one in value).flatMap((one) => placesOf(value[one], rest, [ ...place, one ]))
  }

  const has = (event, path) => placesOf(event, segments(path)).length > 0

  // The first value there that is not empty.
  function valueAt(event, path) {
    const values = placesOf(event, segments(path)).map((place) => place.reduce((value, key) => value[key], event))
    const [ first ] = values
    return values.find((value) => value != null && value !== "") ?? first
  }

  const usesOf = (paths, how) => Object.fromEntries(paths.map((path) => [ path, how(path) ]).filter(([ , use ]) => use))

  // ---------- a flow ----------

  // Calls fn(value, at, step) for every value of a flow. `at` is the path of the item that the value is read from, or "",
  // and `step` is the id of the Send whose text has it. The value of a rule has none.
  function forValues(flow, fn) {
    const value = (v, at, step) => {
      fn(v, at, step)
      for (const f of v.fns) for (const arg of Object.values(f)) if (isObject(arg)) value(arg, at, step)
    }
    const parts = (list, at, step) => {
      for (const part of list) {
        if (part.t === "value") value(part.value, at, step)
        if (part.t !== "each") continue
        const items = `${at && `${at}.`}${part.list.path}.*` // before fn can move the list
        value(part.list, at, step)
        parts(part.parts, items, step)
      }
    }
    const rules = (owner) => (owner.rules || []).forEach((rule) => value(rule.value, ""))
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

  // Only what the event reached counts, since a Route can send it past the Send that reads the field.
  function missedByFlow(flow, run, base, lost, sure, { steps }) {
    const shown = new Set(), compared = new Set()
    forValues(flow, (v, at, step) => {
      if (step === undefined) compared.add(pathOf(v, at))
      else if (steps[step]?.reached && !v.fns.some((f) => f.fn === "fallback")) shown.add(pathOf(v, at))
    })
    const known = []
    stringify(flow, (key, value) => {
      if (key === "right") known.push(...[ value ].flat().flatMap((right) => [ right, ...right.split(",").map((one) => one.trim()) ]))
      return value
    })
    known.push(...known.filter((right) => right.trim()).map(Number).filter(Number.isFinite))

    return usesOf(Object.keys(lost), (path) => compared.has(path) && decides(run, base, path, lost[path], known, sure.has(path)) || shown.has(path) && "text")
  }

  // ---------- code ----------
  // Nobody can tell from the code of a person what it reads, so it runs on the event as it came, and again with a lost
  // field put back.

  const MOST = 16 // fields to try
  const KNOWN = 10 // texts and numbers of the code to try in each

  function missedByCode({ code }, run, base, lost, sure) {
    const named = Object.keys(lost).sort().filter((path) => new RegExp(`(?<![\\w$])${escaped(segments(path).at(-1))}(?![\\w$])`).test(code)).slice(0, MOST)
    const known = unique([ ...code.matchAll(/(["'`])((?:(?!\1)[^\\\n]){1,60})\1/g) ].map((match) => match[2])).slice(0, KNOWN)
      .concat(unique((code.match(/(?<![\w$.])\d+(\.\d+)?/g) || []).map(Number)).slice(0, KNOWN))

    return markingBlanks(() => usesOf(named, (path) => {
      const full = run(put(base, path, lost[path])), without = run(put(base, path, undefined))
      if (without.status === "error" || full.status === "send" && without.status === "send" && hole(full.output, without.output, Object.values(lost))) return "text"
      return decides(run, base, path, lost[path], known, sure.has(path))
    }))
  }

  // JSON leaves out what is undefined, and has null for NaN and for an invalid date. While fn runs, it has the words
  // that a text has for them, so that they show in what the code returns and in what it writes as JSON itself.
  function markingBlanks(fn) {
    JSON.stringify = (value, replacer, space) => {
      if (value === undefined || Array.isArray(replacer)) return stringify(value, replacer, space)
      return stringify(value, function (key, json) {
        const out = typeof replacer === "function" ? replacer.call(this, key, json) : json
        if (out === null && this[key] instanceof Date) return "Invalid Date"
        return Number.isNaN(out) || out === undefined && json === undefined ? String(out) : out
      }, space)
    }
    try { return fn() } finally { JSON.stringify = stringify }
  }

  // Whether an output without some of these values has a blank somewhere, where the one with them has more. A part that
  // the code leaves out, or writes in another way, is no blank.
  function hole(full, without, values) {
    if (isObject(full) && isObject(without)) return Object.keys(full).some((key) => key in without && hole(full[key], without[key], values))
    if (Array.isArray(full) && Array.isArray(without) && without.length) return full.length === without.length && full.some((item, k) => hole(item, without[k], values))
    const a = flat(full), b = flat(without)
    return marks(without) > marks(full) || values.some((value) => cutOut(a, b, value)) || cutOutAll(a, b, values)
  }

  const marks = (value) => (text(value).match(/undefined|NaN|Invalid Date/g) || []).length
  const flat = (value) => (Array.isArray(value) ? value.map(flat).join(" ") : text(value))
  const words = (string) => string.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []

  // Whether b is a with nothing but this value, or a part of it, cut out. Code that leaves out a colon before the value as
  // well is ready for it to be missing.
  function cutOut(a, b, value) {
    const shown = text(value), gaps = [ "", "null" ]
    if (a === b) return false
    if (shown && gaps.some((gap) => a.split(shown).join(gap) === b)) return true

    let start = 0, end = 0
    while (start < a.length && a[start] === b[start]) start++
    while (end < Math.min(a.length, b.length) - start && a.at(-1 - end) === b.at(-1 - end)) end++
    const [ , before, inner, after ] = /^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}]*)$/su.exec(a.slice(start, a.length - end))
    const cut = words(inner), all = words(shown)
    return gaps.includes(b.slice(start, b.length - end)) && cut.length > 0 && shown.startsWith(before) && shown.endsWith(after) &&
      (all.join("").includes(cut.join("")) || typeof value === "object" && cut.every((word) => all.includes(word)))
  }

  // Whether b is a with all of these values cut out, the longest first, since one can hold another, as an address holds a
  // name.
  function cutOutAll(a, b, values) {
    const shown = [ ...new Set(values.map((value) => text(value)).filter(Boolean)) ].sort((x, y) => y.length - x.length)
    return a !== b && shown.length > 1 && [ "", "null" ].some((gap) => shown.reduce((rest, one) => rest.split(one).join(gap), a) === b)
  }

  // ---------- deciding ----------

  // Whether the field decides what the message does, as "rule" or "unsure". `sure` says that it had this value, and `known`
  // are the texts and the numbers that the transform has.
  //
  // For another value than the one that the event had, only being there counts. Without the field, a message that compares
  // it does what it does for a value that it does not know, and something else for one that it knows.
  function decides(run, base, path, value, known, sure) {
    const results = new Map()
    const resultOf = (other) => {
      const key = String(stringify(other))
      if (!results.has(key)) results.set(key, run(put(base, path, other)))
      return results.get(key)
    }
    const without = resultOf(undefined), others = typeof value === "boolean" ? [ !value ] : unique([ -1, 1e9 ].map((number) => swapped(value, "postie", number)))
    const same = (other) => { const { status, output } = resultOf(other); return stringify([ status, output ]) === stringify([ without.status, without.output ]) }

    const { status } = resultOf(value), compares = () => others.some(same) && !unique([ ...others, value, ...known.map((one) => swapped(value, one, one)) ]).every(same)
    if (status !== "error" && status !== without.status) return sure || others.every((other) => resultOf(other).status === status) ? "rule" : "unsure"
    return sure ? !same(value) && compares() && "rule" : compares() && "unsure"
  }

  // The value with every text and every number in it replaced, where the other is one as well.
  function swapped(value, string, number) {
    if (Array.isArray(value)) return value.map((inner) => swapped(inner, string, number))
    if (isObject(value)) return Object.fromEntries(Object.entries(value).map(([ key, inner ]) => [ key, swapped(inner, string, number) ]))
    const other = typeof value === "number" ? number : string
    return value === null || typeof value === typeof other ? other : value
  }

  const unique = (values) => [ ...new Map(values.map((value) => [ stringify(value), value ])).values() ]

  // The event with a value where the path leads, in every item for a *, or without what is there.
  function put(event, path, value) {
    const into = (target, [ key, ...rest ]) => {
      for (const one of key === "*" ? Object.keys(target) : [ key ]) {
        if (!rest.length && value === undefined) delete target[one]
        else if (!rest.length) target[one] = copy(value)
        else {
          if (target[one] == null || typeof target[one] !== "object") {
            if (value === undefined) continue
            target[one] = rest[0] === "*" ? [ null ] : {}
          }
          into(target[one], rest)
        }
      }
    }
    const changed = copy(event)
    into(changed, segments(path))
    return changed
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

  // The numbers of the old path in place of the * of the new one.
  function filled(to, from) {
    const numbers = segments(from).filter((key) => /^\d+$/.test(key))
    return segments(to).map((key) => (key === "*" ? numbers.shift() : key)).join(".")
  }

  const NAME = /^[A-Za-z_$][\w$]*$/
  const escaped = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")

  // Only where the code writes out the whole path from body or headers.
  function moveInCode(code, [ root, ...keys ], [ to, ...next ]) {
    if (!keys.length || keys.includes("*")) return code
    const helper = (from, path) => `read(${from}, ${JSON.stringify(path.join("."))})` // as codegen.js writes an odd key
    if (code.includes(helper(root, keys))) return code.split(helper(root, keys)).join(helper(to, next))

    const key = (k) => `(?:\\s*\\??\\.\\s*${escaped(k)}(?![\\w$])|\\s*(?:\\?\\.)?\\[\\s*(?:"${escaped(k)}"|'${escaped(k)}')\\s*\\])`
    const pattern = new RegExp(`(?<![\\w$.])${root}${keys.map(key).join("")}`, "g")
    return code.replace(pattern, (found) => {
      const dot = found.includes("?.") || next.length !== keys.length ? "?." : ""
      return to + next.map((k) => (NAME.test(k) ? `${dot || "."}${k}` : `${dot}[${JSON.stringify(k)}]`)).join("")
    })
  }

  root.PostieReads = { missed, compare, move, has }
})(globalThis)
