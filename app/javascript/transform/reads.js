// What becomes of a message when the events change their shape, which only the server asks, and the same flow with fields
// read from another place. The server does not load this file for a delivery.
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
  const copy = (value) => JSON.parse(stringify(value))

  // Which of the lost fields the message misses in this event, as { path: how }:
  //
  //   text    it has a blank there, or fails
  //   rule    the field decides what it sends, or whether it sends anything, and it would have done something else
  //   unsure  the same, but only for some values, and nobody knows the one that this event would have had
  //
  // A text to use when the field is empty misses nothing.
  function missed(kind, flow, input, lost, moves, nonce) {
    const deliver = (event) => root.PostieEdges.deliver(kind, flow, event, nonce)
    const whole = asBefore(input, lost, moves)
    const before = deliver(whole), now = deliver(input)
    if (before.status === "error") return {} // for a reason of its own

    // An event that fails or goes nowhere can miss several fields at once, so each is tried with the others put back.
    const sent = now.status === "send", base = sent ? input : whole
    const values = Object.fromEntries(Object.keys(lost).map((path) => [ path, valueAt(whole, path) ]))
    const sure = new Set(Object.keys(moves).filter((path) => has(input, moves[path])))
    const found = missedOn(base, flow, deliver, values, sure, (sent ? now : before).trace)
    // No field alone stops or starts the message, so all of them do.
    if (before.status !== now.status && !Object.keys(found).length) for (const path of outermost(Object.keys(lost))) found[path] = "rule"
    return found
  }

  // What the message does for an event of the new shape, next to what another one did for the same event in the old shape.
  // `old` says that the event has the old one. { now: status, before: status, same: payload, blank: more blanks }
  //
  // A blank is what opened the alarm, measured on the same output: an empty value, or a hole where the value was, next to
  // what the other message made of the event while it had the field. So no message that postie counted as a blank is whole
  // after a save that still leaves one.
  function compare(kind, flow, earlier, input, old, lost, moves, nonce) {
    const [ was, is ] = old ? [ input, asNow(input, lost, moves) ] : [ asBefore(input, lost, moves), input ]
    const [ before, now ] = [ [ earlier.kind, earlier.transform, was ], [ kind, flow, is ] ]
      .map(([ to, message, event ]) => root.PostieEdges.deliver(to, message, event, nonce))
    const holes = before.status === "send" && now.status === "send" && hole(before.output, now.output, Object.keys(lost).map((path) => valueAt(was, path)))

    return { now: now.status, before: before.status, same: now.status === before.status && stringify(now.payload) === stringify(before.payload), blank: holes || blanks(now) > blanks(before) }
  }

  // The values that the event reached and that are empty.
  function blanks({ status, trace }) {
    return status === "send" ? Object.values(trace.values).flat().filter((value) => value == null || value === "").length : 0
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

  // ---------- the values of a flow ----------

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
  function missedOn(base, flow, run, lost, sure, { steps }) {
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

  // ---------- holes ----------

  // Whether a text without some of these values has a hole, where the one with them has more. One that another flow writes in
  // another way has none.
  function hole(full, without, values) {
    return Object.keys(full).some((name) => name in without && values.some((value) => cutOut(full[name], without[name], value)))
  }

  const words = (string) => string.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []

  // Whether b is a with nothing but this value, or a part of it, cut out. A flow that leaves out the colon before the value as
  // well means to go without it.
  function cutOut(a, b, value) {
    const shown = text(value)
    if (a === b) return false
    if (shown && a.split(shown).join("") === b) return true

    let start = 0, end = 0
    while (start < a.length && a[start] === b[start]) start++
    while (end < Math.min(a.length, b.length) - start && a.at(-1 - end) === b.at(-1 - end)) end++
    const [ , before, inner, after ] = /^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}]*)$/su.exec(a.slice(start, a.length - end))
    const cut = words(inner), all = words(shown)
    return start + end === b.length && cut.length > 0 && shown.startsWith(before) && shown.endsWith(after) &&
      (all.join("").includes(cut.join("")) || typeof value === "object" && cut.every((word) => all.includes(word)))
  }

  // ---------- deciding ----------

  // Whether the field decides what the message does, as "rule" or "unsure". `sure` says that it had this value, and `known`
  // are the texts and the numbers that the flow has.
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

  // The flow with each field of moves, { from: to }, read from its new place. What it cannot change stays.
  function move(flow, moves) {
    const moved = copy(flow)
    forValues(moved, (v, at) => {
      const to = moves[pathOf(v, at)]
      if (!to) return
      const items = moves[norm(at).replace(/\.\*$/, "")] // the list of the item can move as well
      const under = at && `${items ? `${items}.*` : norm(at)}.`
      if (to.startsWith(under)) v.path = filled(to.slice(under.length), v.path)
    })
    return moved
  }

  // The numbers of the old path in place of the * of the new one.
  function filled(to, from) {
    const numbers = segments(from).filter((key) => /^\d+$/.test(key))
    return segments(to).map((key) => (key === "*" ? numbers.shift() : key)).join(".")
  }

  root.PostieReads = { missed, compare, move, has }
})(globalThis)
