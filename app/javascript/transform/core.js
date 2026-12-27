// The transform: one received webhook (the envelope) through a flow of steps to an output, or a skip.
//
//   Envelope = { body, headers: { lowercase name: text }, event: { id, url, received_at }, source: { name } }
//   Flow     = { steps: Step[] }
//   Step     = filter { id, match, rules } | route { id, cases, otherwise } | send { id, fields }
//   Case     = { id, label, match, rules, steps: (filter | send)[] }
//   Rule     = { value: Value, op, right? }       Value = { path, fns: Fn[] }       Text = Part[]
//   Part     = text { text } | value { value } | token { token } | each { list, sep, parts, most? }
//
// `most` is how many items an each writes. It counts the others, and without a `most` it writes them all.
// An edge says how the values of an event go into a text (`fill`), so that they are never read as what a person typed.
//
// Steps run top to bottom. A send sends and ends the run. A filter that fails skips; one without rules
// lets every event through. A route ends the run: the first case whose rules match runs its steps,
// "everything else" runs when none does, and a case without rules takes no event.
//
// The core knows no source and no destination. A destination edge (edges.js) names the field of a send and
// adds its formats and tokens. This file is a classic script without import, export, eval or clock,
// so the browser and the server (QuickJS) run it as it is.
(function (root) {
  "use strict"

  const has = (object, key) => object != null && typeof object === "object" && Object.prototype.hasOwnProperty.call(object, key)
  const isObject = (value) => value != null && typeof value === "object" && !Array.isArray(value)

  // ---------- what a run reads ----------
  // QuickJS reads the clock for the time limit once every 10,000 calls and loops, never inside one call
  // of the engine, and a search for m characters in a text of n compares up to n × m of them. So a run
  // counts what it reads and stops at READ_LIMIT, the same in the browser and on the server: each
  // character of a value it turns into text or a number, three for each key it lists, and for a search,
  // before it starts, n × m / SEARCH_SPEED, since a comparison takes an eighth of the time. A list of
  // nulls holds nothing to read, yet a For each goes through every item, and a search of a list through
  // every item up to the one it finds, so a run also counts PART_COST for each value it reads, each
  // format it applies and each item of a list that a search compares, and for a For each, before it
  // starts, PART_COST for each item and each part of each item.
  // A For each also writes its text parts and the text between items once for each item, so it counts
  // their characters for each item too, before it starts. A large event has more time, so its run may
  // read READ_TIMES as many characters as the event has. Outside a run nothing is counted.
  //
  // A flow of a few calls that each take long would never bring QuickJS to its clock, so a run makes it
  // look after every LOOK_AFTER characters. One call can still run past the time limit, such as a search
  // as long as READ_LIMIT allows, or JSON.stringify of a megabyte of numbers like 1e300. Then a small
  // event usually ends in less than 2 seconds.

  const READ_LIMIT = 100_000_000
  const READ_TIMES = 40
  const SEARCH_SPEED = 8
  const PART_COST = 128
  const LOOK_AFTER = 250_000
  const READ_TOO_MUCH = new Error("The transform reads too much.")
  const readsMoreThan = (limit) => `The transform reads more than ${Math.floor(limit / 1e6)} million characters. A search reads its text once for every ${SEARCH_SPEED} characters it looks for.`
  let unread = Infinity, unlooked = 0

  function charge(n) {
    if ((unread -= n) < 0) throw READ_TOO_MUCH
    if ((unlooked += n) > LOOK_AFTER) {
      for (let turn = 0; turn < 10_000; turn++); // after so many, QuickJS looks
      unlooked = 0
    }
  }

  // ---------- values ----------

  function text(value) {
    if (value == null) return ""
    const out = typeof value === "string" ? value : typeof value === "object" ? JSON.stringify(value) : String(value)
    charge(out.length)
    return out
  }

  // Where part first is in whole, or -1.
  function search(whole, part) {
    charge(whole.length * part.length / SEARCH_SPEED)
    return whole.indexOf(part)
  }

  function list(value) {
    if (Array.isArray(value)) return value
    return value == null ? [] : [ value ]
  }

  function contains(value, part) {
    if (Array.isArray(value)) {
      return value.some((item) => {
        charge(PART_COST)
        return text(item) === text(part)
      })
    }
    return search(text(value), text(part)) >= 0
  }

  function isEmpty(value) {
    if (value == null || value === "") return true
    if (Array.isArray(value)) return value.length === 0
    if (typeof value !== "object") return false
    const keys = Object.keys(value).length
    charge(3 * keys)
    return keys === 0
  }

  // An object or a list of several items is no number. Number would make a text of it first, which can
  // take long, and fails for an object with a field toString.
  function number(value) {
    if (isObject(value) || Array.isArray(value) && value.length > 1) return NaN
    if (Array.isArray(value) && typeof value[0] === "object") return number(value[0])
    if (typeof value === "string") charge(value.length)
    return Number(value)
  }

  // The text after the first match, or all of it when nothing matches.
  function textAfter(value, find) {
    const whole = text(value), part = text(find)
    const at = part === "" ? -1 : search(whole, part)
    return at < 0 ? whole : whole.slice(at + part.length)
  }

  // The text before the first match, or all of it when nothing matches.
  function textBefore(value, find) {
    const whole = text(value), part = text(find)
    const at = part === "" ? -1 : search(whole, part)
    return at < 0 ? whole : whole.slice(0, at)
  }

  function replace(value, find, by) {
    const whole = text(value), part = text(find)
    if (part === "") return whole
    charge(whole.length * part.length / SEARCH_SPEED)
    return whole.split(part).join(text(by))
  }

  // The first line that says something.
  const firstLine = (value) => text(value).trimStart().split(/[\r\n]/, 1)[0].trimEnd()

  // The first n characters, an emoji counting as one: cutting between the two halves of one would
  // leave text that is not Unicode.
  function first(value, n) {
    const whole = text(value)
    let end = 0
    for (let k = 0; k < n && end < whole.length; k++) end += whole.codePointAt(end) > 0xffff ? 2 : 1
    return whole.slice(0, end)
  }

  // Only epoch numbers and ISO 8601 texts are times, so no engine or time zone changes a result.
  function seconds(value) {
    let at = null
    if (typeof value === "number") {
      at = Number.isFinite(value) ? Math.floor(value < 1e12 ? value : value / 1000) : null
    } else {
      const iso = /^(\d{4}-\d\d-\d\d)(?:(T\d\d:\d\d(?::\d\d(?:\.\d+)?)?)(Z|[+-]\d\d:?\d\d)?)?$/.exec(text(value).trim())
      if (iso) {
        const zone = iso[3] ? iso[3].replace(/^([+-]\d\d)(\d\d)$/, "$1:$2") : iso[2] ? "Z" : ""
        const ms = Date.parse(iso[1] + (iso[2] || "") + zone)
        at = Number.isFinite(ms) ? Math.floor(ms / 1000) : null
      }
    }
    return at !== null && Math.abs(at) <= 8640000000000 ? at : null
  }

  // "relative" counts from when postie received the event, never from the clock.
  function formatDate(value, style, now) {
    const at = seconds(value)
    if (at == null) return text(value)
    const iso = new Date(at * 1000).toISOString()
    const base = seconds(now)
    if (style === "date") return iso.slice(0, 10)
    if (style !== "relative" || base == null) return iso.slice(0, 16).replace("T", " ") + " UTC"
    const gap = Math.abs(base - at)
    if (gap < 45) return "just now"
    const [ n, unit ] = gap < 2700 ? [ Math.round(gap / 60), "minute" ] : gap < 79200 ? [ Math.round(gap / 3600), "hour" ] : [ Math.round(gap / 86400), "day" ]
    const span = `${n} ${unit}${n === 1 ? "" : "s"}`
    return base >= at ? `${span} ago` : `in ${span}`
  }

  const segments = (path) => text(path).split(".").filter((key) => key !== "")

  function read(value, path) {
    for (const key of segments(path)) value = has(value, key) ? value[key] : undefined
    return value
  }

  // Whether a field is missing beside others. An object that is empty this time says nothing about its fields, and neither does
  // a list with fewer items.
  function lacks(value, path) {
    for (const key of path.split(".").filter(Boolean)) {
      if (!has(value, key)) {
        if (!isObject(value)) return value != null && value !== "" && !Array.isArray(value)
        for (const other in value) return true // sooner than a list of all its keys
        return false
      }
      value = value[key]
    }
    return false
  }

  // ---------- rules ----------
  // Each operator reads a normalized right side. `types` are the value types the editor offers it for.

  const oneOf = (right) => (Array.isArray(right) ? right.map(text) : text(right).split(",").map((s) => s.trim()))
  const OPS = {
    "is": { types: [ "text", "number" ], right: text, test: (a, r) => text(a) === r },
    "is not": { types: [ "text", "number" ], right: text, test: (a, r) => text(a) !== r },
    "is one of": { types: [ "text", "number" ], right: oneOf, test: (a, r) => r.includes(text(a)) },
    "contains": { types: [ "text", "list" ], right: text, test: (a, r) => contains(a, r) },
    "starts with": { types: [ "text" ], right: text, test: (a, r) => text(a).startsWith(r) },
    "ends with": { types: [ "text" ], right: text, test: (a, r) => text(a).endsWith(r) },
    "greater than": { types: [ "number" ], right: (r) => Number(text(r)), test: (a, r) => number(a) > r },
    "less than": { types: [ "number" ], right: (r) => Number(text(r)), test: (a, r) => number(a) < r },
    "is empty": { types: [ "text", "list", "object", "null" ], unary: true, test: (a) => isEmpty(a) },
    "is not empty": { types: [ "text", "list", "object", "null" ], unary: true, test: (a) => !isEmpty(a) },
    "is true": { types: [ "bool" ], unary: true, test: (a) => a === true },
    "is false": { types: [ "bool" ], unary: true, test: (a) => a === false }
  }
  const testRule = (rule, left) => OPS[rule.op].test(left, OPS[rule.op].unary ? undefined : OPS[rule.op].right(rule.right))

  // ---------- formats: the functions on a pill ----------
  // `run` gives the result, `out` its type, `on` the value types the editor offers the format for, and
  // `args` the type of each setting. A destination adds its own formats (edges.js) with the same shape.

  const chars = (n) => { const k = Math.floor(Number(n)); return Number.isFinite(k) && k > 0 ? k : 0 }
  const STYLES = [ "datetime", "date", "relative" ]
  const FNS = {
    first: {
      title: "First characters", out: "text", on: [ "text", "number" ], args: { n: "number" },
      label: (f) => `First ${chars(f.n)} characters`,
      run: (v, f) => first(v, chars(f.n))
    },
    line: { title: "First line", out: "text", on: [ "text" ], args: {}, run: firstLine },
    after: {
      title: "Text after", out: "text", on: [ "text" ], args: { find: "text" },
      label: (f) => `Text after "${text(f.find)}"`,
      run: (v, f) => textAfter(v, f.find)
    },
    before: {
      title: "Text before", out: "text", on: [ "text" ], args: { find: "text" },
      label: (f) => `Text before "${text(f.find)}"`,
      run: (v, f) => textBefore(v, f.find)
    },
    replace: {
      title: "Replace", out: "text", on: [ "text" ], args: { find: "text", with: "text" },
      label: (f) => `Replace "${text(f.find)}" with "${text(f.with)}"`,
      run: (v, f) => replace(v, f.find, f.with)
    },
    upper: { title: "UPPER CASE", out: "text", on: [ "text" ], args: {}, run: (v) => text(v).toUpperCase() },
    lower: { title: "lower case", out: "text", on: [ "text" ], args: {}, run: (v) => text(v).toLowerCase() },
    count: { title: "Count", out: "number", on: [ "list" ], args: {}, run: (v) => list(v).length },
    fallback: {
      title: "If empty, use", out: "any", on: [ "text", "number", "null", "list", "object", "bool" ], args: { value: "text" },
      label: (f) => `If empty, use "${text(f.value)}"`,
      run: (v, f) => (isEmpty(v) ? text(f.value) : v)
    },
    date: {
      title: "Date", out: "text", on: [ "date" ], args: { style: STYLES },
      label: (f) => ({ relative: "Date, relative to receipt", date: "Date only" })[f.style] || "Date and time in UTC",
      run: (v, f, ctx) => formatDate(v, f.style, ctx.now)
    }
  }
  const fnOf = (name, edge) => (has(FNS, name) ? FNS[name] : edge && has(edge.fns, name) ? edge.fns[name] : null)

  // ---------- validation ----------
  // The first fault that keeps a flow from running for a destination, as { step, message }, or null.
  // The server refuses to save a flow with a fault, so this checks everything the editor would not write.

  const STEP_TYPES = [ "filter", "route", "send" ]
  const ID = /^[A-Za-z][A-Za-z0-9-]{0,31}$/
  const MAX_EACH_DEPTH = 2

  function validate(flow, edge) {
    const where = edge.title
    const ids = new Set()
    const fault = (step, message) => ({ step, message })
    const isText = (value) => typeof value === "string"

    // `plain` names a value that takes no destination format, whose markup a later format could edit.
    const value = (v, step, plain = null) => {
      if (!isObject(v) || !isText(v.path) || !Array.isArray(v.fns)) return fault(step, "A field has no path.")
      let fromDestination = false
      for (const f of v.fns) {
        const def = isObject(f) && isText(f.fn) ? fnOf(f.fn, edge) : null
        if (!def) return fault(step, `"${isObject(f) ? text(f.fn) : text(f)}" is not a format for ${where}.`)
        const ownFormat = !has(FNS, f.fn)
        if (ownFormat && plain) return fault(step, `${def.title} cannot format ${plain}.`)
        if (fromDestination) return fault(step, `${where} formats come last: ${def.title} cannot follow one.`)
        fromDestination = ownFormat
        for (const [ name, type ] of Object.entries(def.args)) {
          const arg = f[name]
          if (arg === undefined && def.optional && def.optional.includes(name)) continue
          const ok = type === "number" ? (typeof arg === "number" && Number.isFinite(arg)) || (isText(arg) && arg.trim() !== "" && Number.isFinite(Number(arg)))
            : type === "text" ? isText(arg)
            : type === "value" ? !value(arg, step, "the URL of a link")
            : Array.isArray(type) ? type.includes(arg)
            : false
          if (!ok) return type === "value" ? value(arg, step, "the URL of a link") || fault(step, `${def.title} has a wrong ${name}.`) : fault(step, `${def.title} has a wrong ${name}.`)
        }
      }
      return null
    }

    const rules = (owner, step) => {
      if (owner.match !== "all" && owner.match !== "any") return fault(step, "A rule group matches all or any of its rules.")
      if (!Array.isArray(owner.rules)) return fault(step, "The rules are not a list.")
      for (const rule of owner.rules) {
        if (!isObject(rule) || !has(OPS, rule.op)) return fault(step, `"${isObject(rule) ? text(rule.op) : ""}" is not a rule.`)
        const right = OPS[rule.op].unary ? rule.right === undefined
          : rule.op === "is one of" ? isText(rule.right) || (Array.isArray(rule.right) && rule.right.every(isText))
          : isText(rule.right)
        if (!right) return fault(step, `The value of a rule "${rule.op}" is wrong.`)
        const bad = value(rule.value, step)
        if (bad) return bad
      }
      return null
    }

    const parts = (list, step, depth) => {
      if (!Array.isArray(list)) return fault(step, "A text is not a list of parts.")
      for (const part of list) {
        if (!isObject(part)) return fault(step, "A part of a text is wrong.")
        if (part.t === "text") {
          if (!isText(part.text)) return fault(step, "A part of a text has no text.")
        } else if (part.t === "value") {
          const bad = value(part.value, step)
          if (bad) return bad
        } else if (part.t === "token") {
          if (!isText(part.token) || !edge.call(part.token)) return fault(step, `@${text(part.token)} has no ${where} version. Remove it from the Send.`)
        } else if (part.t === "each") {
          if (depth >= MAX_EACH_DEPTH) return fault(step, `"For each" goes ${MAX_EACH_DEPTH} levels deep at most.`)
          if (!isText(part.sep)) return fault(step, `"For each" has no text between its lines.`)
          if (part.most !== undefined && !(Number.isInteger(part.most) && part.most > 0)) return fault(step, `"at most" has to be a whole number, 1 or more. Leave it empty for all items.`)
          const bad = value(part.list, step, "the list of a For each") || parts(part.parts, step, depth + 1)
          if (bad) return bad
        } else {
          return fault(step, `"${text(part.t)}" is not a part of a text.`)
        }
      }
      return null
    }

    const id = (owner) => {
      if (!isText(owner.id) || !ID.test(owner.id)) return fault(null, "A step has a wrong id.")
      if (ids.has(owner.id)) return fault(owner.id, `Two steps have the id ${owner.id}.`)
      ids.add(owner.id)
      return null
    }

    const steps = (list, inCase) => {
      if (!Array.isArray(list)) return fault(null, "The steps are not a list.")
      for (const [ k, step ] of list.entries()) {
        if (!isObject(step) || !STEP_TYPES.includes(step.type)) return fault(null, `"${isObject(step) ? text(step.type) : ""}" is not a step. A step is filter, route or send.`)
        const bad = id(step)
        if (bad) return bad
        if (step.type !== "filter" && k < list.length - 1) return fault(step.id, `A ${step.type === "send" ? "Send" : "Route"} ends the run, so no step can follow it.`)
        if (step.type === "filter") {
          const bad = rules(step, step.id)
          if (bad) return bad
        } else if (step.type === "send") {
          if (!isObject(step.fields)) return fault(step.id, "A Send has no fields.")
          for (const name of Object.keys(step.fields)) {
            if (name !== edge.field) return fault(step.id, `${where} has no field ${name}.`)
            const bad = parts(step.fields[name], step.id, 0)
            if (bad) return bad
          }
        } else {
          if (inCase) return fault(step.id, "A Route cannot sit inside a case. Add the rules to the case instead.")
          if (!Array.isArray(step.cases)) return fault(step.id, "The cases of a Route are not a list.")
          for (const c of step.cases) {
            if (!isObject(c)) return fault(step.id, "A case is wrong.")
            const bad = id(c) || (c.label !== undefined && !isText(c.label) ? fault(c.id, "The name of a case is not text.") : null) || rules(c, c.id) || steps(c.steps, true)
            if (bad) return bad
          }
          const bad = steps(step.otherwise, true)
          if (bad) return bad
        }
      }
      return null
    }

    if (!isObject(flow)) return fault(null, 'A transform is { "steps": [...] }.')
    return steps(flow.steps, false)
  }

  // The fields of a webhook that a flow reads, by the value that reads each. One in the items of a list is body.items.*.name.
  // A value with a text for when it is empty is not here, since its message has no gap.
  function fieldsIn(flow) {
    const names = new Map()
    const collect = (one, around) => {
      const named = (...path) => [ around, ...path ].filter(Boolean).join(".")
      if (Array.isArray(one)) one.forEach((each) => collect(each, around))
      else if (isObject(one)) {
        if (one.fns && /^(body|headers)\./.test(named(one.path)) && !one.fns.some((f) => f.fn === "fallback")) names.set(one, named(one.path))
        collect(Object.values(one.t === "each" ? { list: one.list } : one), around)
        if (one.t === "each") collect(one.parts, named(one.list.path, "*"))
      }
    }
    collect(flow.steps, "")
    return names
  }

  // ---------- running ----------

  function evalValue(v, scope, ctx) {
    charge(PART_COST * (1 + v.fns.length))
    let result = read(scope, v.path)
    if (ctx.found) note(ctx, v, scope, result)
    for (const f of v.fns) result = fnOf(f.fn, ctx.edge).run(result, f, ctx, scope)
    return result
  }

  // Whether the event had each field that the run looked for. Any item of a list that has one is enough, and only the first
  // that has none says whether it is missing, so that a long list takes no longer.
  function note({ found, names }, v, scope, value) {
    const name = names.get(v)
    if (!name || found[name]) return
    if (value !== undefined) found[name] = true
    else if (!(name in found)) found[name] = lacks(scope, v.path) ? false : undefined
  }

  // A recorder keeps what the editor shows for one event: each rule's left value and verdict, each pill's
  // value (a list of values inside "for each"), and the item count of each "for each".
  function recorder() {
    const rec = { rules: {}, values: {}, each: {} }
    rec.rule = (key, left, ok) => { rec.rules[key] = { left, ok } }
    rec.value = (key, v, item) => {
      if (item == null) rec.values[key] = v
      else (rec.values[key] = rec.values[key] || [])[item] = v
    }
    rec.count = (key, n) => { rec.each[key] = n }
    return rec
  }

  // Runs a valid flow for one envelope. The result is { status: "send", output } | { status: "skip" } |
  // { status: "error", message, step }, each with a trace of what the run reached. options.preview also
  // evaluates the rules and texts the run did not reach, into trace.preview, for the editor. options.found takes what the run
  // found, { name of a field: whether the event had it }, and options.size is the length of the input as JSON, which lets a run
  // read more of a large event, both for the server.
  function interpret(flow, input, edge, options) {
    const trace = { steps: {}, rules: {}, cases: {}, values: {}, each: {}, stop: null }
    const ctx = { input, edge, helpers: edge.helpers, now: input && input.event && input.event.received_at, found: options && options.found }
    if (ctx.found) ctx.names = fieldsIn(flow)
    ctx.value = (v, scope) => evalValue(v, scope, ctx)
    const live = recorder()

    const group = (owner, kind, rec) => {
      if (!owner.rules.length) return kind === "filter"
      const oks = owner.rules.map((rule, k) => {
        const left = evalValue(rule.value, input, ctx)
        const ok = testRule(rule, left)
        rec.rule(owner.id + ".r" + k, left, ok)
        return ok
      })
      return owner.match === "any" ? oks.some(Boolean) : oks.every(Boolean)
    }
    const render = (parts, write, scope, rec, key, item) => {
      let out = ""
      parts.forEach((part, i) => {
        const k = key + "." + i
        if (part.t === "text") out += part.text
        else if (part.t === "value") {
          const v = evalValue(part.value, scope, ctx)
          rec.value(k, v, item)
          out += write(v, part)
        } else if (part.t === "token") out += ctx.helpers.mention(part.token)
        else {
          const items = list(evalValue(part.list, scope, ctx))
          if (item == null) rec.count(k, items.length)
          const shown = items.slice(0, part.most), rest = items.length - shown.length
          const written = part.parts.reduce((n, p) => n + (p.t === "text" ? p.text.length : 0), part.sep.length)
          charge(shown.length * (PART_COST * (1 + part.parts.length) + written))
          if (!shown.length) out += part.none || ""
          else out += [ ...shown.map((one, j) => render(part.parts, write, one, rec, k, j)), ...(rest && !part.bare ? [ `…and ${rest} more` ] : []) ].join(part.sep)
        }
      })
      return out
    }
    const fields = (step, rec) => {
      const { parts, write, end = (string) => string } = edge.fill(step.fields[edge.field] || [])
      return { [edge.field]: end(render(parts, write, input, rec, step.id + "." + edge.field, null)) }
    }
    const skip = (step, at) => { trace.stop = { step, status: "skip", at }; return { status: "skip", trace } }
    const walk = (steps) => {
      for (const step of steps) {
        trace.steps[step.id] = { reached: true, passed: false }
        if (step.type === "filter") {
          const ok = group(step, "filter", live)
          trace.steps[step.id].passed = ok
          if (!ok) return skip(step.id, "filter")
        } else if (step.type === "route") {
          const hit = step.cases.find((c) => group(c, "case", live))
          trace.cases[step.id] = hit ? hit.id : "otherwise"
          trace.steps[step.id].passed = true
          if (hit) trace.steps[hit.id] = { reached: true, passed: true }
          return walk(hit ? hit.steps : step.otherwise) || skip(hit ? hit.id : step.id, hit ? "case" : "otherwise")
        } else {
          trace.steps[step.id].passed = true
          const output = fields(step, live)
          trace.stop = { step: step.id, status: "send" }
          return { status: "send", output, trace }
        }
      }
      return null
    }

    let result
    const limit = Math.max(READ_LIMIT, READ_TIMES * (options?.size ?? 0))
    unread = limit
    try {
      result = walk(flow.steps) || skip(null, "end")
    } catch (e) {
      // The message of an engine error can quote the event, so only its name leaves the run.
      result = { status: "error", message: e === READ_TOO_MUCH ? readsMoreThan(limit) : `The run failed inside postie (${e && e.name ? e.name : "Error"}).`, trace }
    } finally {
      unread = Infinity
    }
    Object.assign(trace, { rules: live.rules, values: live.values, each: live.each })
    if (options && options.preview) trace.preview = preview(flow, live, group, fields)
    return result
  }

  // The verdicts and values of the steps the run did not reach. They have no effects, so a preview
  // never changes a result. A preview counts what it reads from READ_LIMIT again, as a run does.
  function preview(flow, live, group, fields) {
    const all = recorder()
    const every = (steps) => {
      for (const step of steps) {
        if (step.type === "filter") group(step, "filter", all)
        else if (step.type === "send") fields(step, all)
        else {
          for (const c of step.cases) { group(c, "case", all); every(c.steps) }
          every(step.otherwise)
        }
      }
    }
    unread = READ_LIMIT
    try { every(flow.steps) } catch (e) { /* a preview only shows what it could compute */ } finally { unread = Infinity }
    const unseen = (from, seen) => {
      const out = {}
      for (const key of Object.keys(from)) if (!has(seen, key)) out[key] = from[key]
      return out
    }
    return { rules: unseen(all.rules, live.rules), values: unseen(all.values, live.values), each: unseen(all.each, live.each) }
  }

  // Validates, then runs. A fault stops the run before it starts and names its step.
  function run(flow, input, edge, options) {
    const fault = validate(flow, edge)
    if (fault) return { status: "error", message: fault.message, step: fault.step, trace: { steps: {}, rules: {}, cases: {}, values: {}, each: {}, stop: { step: fault.step, status: "error" } } }
    return interpret(flow, input, edge, options)
  }

  // Why a run sent nothing, in words: for the editor of the flow as it is, and `past` for what postie keeps with a
  // delivery, since the flow can be another one by the time that a person reads it.
  function whyNothing(flow, { trace }, past = false) {
    const { stop } = trace
    const nothing = past ? "so postie sent nothing." : "so postie sends nothing."
    const has = past ? "had" : "has"
    if (stop.at === "filter") return `Skipped at Only continue if: the event ${past ? "did" : "does"} not match its rules, ${nothing}`
    if (stop.at === "case") return `The ${caseName(flow, stop.step)} case took this event and ${has} no Send, ${nothing}`
    if (stop.at === "otherwise") return `No case matched, and Everything else ${has} no Send, ${nothing}`
    return `The steps ended without a Send, ${nothing}`
  }

  function caseName(flow, id) {
    const { cases } = flow.steps.find((step) => step.type === "route")
    const at = cases.findIndex((c) => c.id === id)
    return cases[at].label || `Case ${at + 1}`
  }

  // The editor reads a value for one event with the code the run uses.
  function value(v, scope, edge, input) {
    const ctx = { input, edge, helpers: edge.helpers, now: input && input.event && input.event.received_at }
    ctx.value = (w, s) => evalValue(w, s, ctx)
    return evalValue(v, scope, ctx)
  }

  root.PostieCore = { OPS, FNS, fnOf, text, list, seconds, read, segments, fieldsIn, testRule, validate, run, whyNothing, value }
})(globalThis)
