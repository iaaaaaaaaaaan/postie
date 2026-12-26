// The flow as the editor holds it, and how values read on screen.
const { PostieCore: Core } = globalThis

// ---------- the flow ----------

// In the editor a text alternates text parts with other parts and starts and ends with a text part,
// so every gap between two pills is a place to type. Empty text parts change no result.
export function normText(parts) {
  const out = []
  for (const part of parts || []) {
    const last = out[out.length - 1]
    if (part.t === "text") {
      if (last && last.t === "text") Object.assign(last, { typed: last.typed || part.typed, text: last.text + part.text })
      else out.push(part)
      continue
    }
    if (!last || last.t !== "text") out.push({ t: "text", text: "" })
    if (part.t === "each") part.parts = normText(part.parts)
    out.push(part)
  }
  if (!out.length || out[out.length - 1].t !== "text") out.push({ t: "text", text: "" })
  return out
}

// Calls fn(step) for every step, the steps of cases and of "everything else" included.
export function forSteps(flow, fn) {
  const visit = (steps) => {
    for (const step of steps) {
      fn(step)
      if (step.type === "route") {
        for (const c of step.cases) visit(c.steps)
        visit(step.otherwise)
      }
    }
  }
  visit(flow.steps)
}

// The rules of a filter, or of the cases of a Route.
const rulesOf = (step) => [ step, ...(step.cases || []) ].flatMap(({ rules }) => rules || [])

// The fields of a Send that the editor shows. The others are for JavaScript.
export const shownFields = (destination) => destination.fields.filter((field) => !field.code)

export function normalize(flow, destination) {
  forSteps(flow, (step) => {
    if (step.type === "send") for (const { name } of shownFields(destination)) step.fields[name] = normText(step.fields[name])
  })
  return flow
}

// The flow as postie stores it: the same, without what only the editor keeps: the empty text parts, the empty titles, and the
// value that a rule had before its check took none.
export function compact(flow) {
  const copy = JSON.parse(JSON.stringify(flow))
  const strip = (parts) => called(parts).filter((part) => part.t !== "text" || part.text !== "").map((part) => (part.t === "each" ? { ...part, parts: strip(part.parts) } : part))
  forSteps(copy, (step) => {
    for (const rule of rulesOf(step)) delete rule.was
    if (step.type !== "send") return
    for (const name of Object.keys(step.fields)) {
      step.fields[name] = strip(step.fields[name])
      if (!step.fields[name].length && Object.keys(step.fields).length > 1) delete step.fields[name]
    }
  })
  return copy
}

// The same flow for another destination: each Send keeps its text, in the new one's main field, without
// the formats and the mentions that the new one lacks, and any other field that both have. A title or a subject
// goes over the text when the new one has no place for it. `lost` are the names of the mentions that it had to
// leave out, such as @here.
export function convert(flow, from, to) {
  const lost = new Set()
  const keeps = ({ t, token }) => {
    if (t !== "token" || to.tokens[token]) return true
    lost.add(from.tokens[token].label)
    return false
  }
  const value = (v) => ({ ...v, fns: v.fns.filter((f) => Core.FNS[f.fn] || to.fns[f.fn]) })
  const parts = (list) => normText(without(called(list), (part) => !keeps(part))
    .map((part) => (part.t === "value" ? { ...part, value: value(part.value) } : part.t === "each" ? { ...part, list: value(part.list), parts: parts(part.parts) } : part)))
  forSteps(flow, (step) => {
    if (step.type === "send") {
      const heading = parts(step.fields[from.heading] || []), main = parts(step.fields[from.main])
      const over = !to.heading && heading.some((part) => part.t !== "text" || part.text.trim())
      const kept = ({ name, label }) => from.fields.some((field) => field.name === name && field.label === label) && step.fields[name]
      step.fields = { ...Object.fromEntries(shownFields(to).map((field) => [ field.name, parts(kept(field) || []) ])), [to.main]: over ? normText([ ...heading, { t: "text", text: "\n" }, ...main ]) : main, ...(to.heading && { [to.heading]: heading }) }
    }
    for (const rule of rulesOf(step)) rule.value = value(rule.value)
  })
  return { flow, lost: [ ...lost ] }
}

// The parts without some of them, and without the space that each had to itself.
function without(list, drops) {
  const kept = []
  list.forEach((part, k) => {
    if (drops(part)) return
    const last = kept.at(-1)
    if (part.t === "text" && k > 0 && drops(list[k - 1]) && (!last || last.t === "text")) {
      const left = last ? last.text : "", starts = kept.length < 2 && left === ""
      const text = starts || /\s$/.test(left) ? part.text.replace(/^ /, "") : part.text
      if (last && (/^[,.:;!?)]/.test(text) || text === "" && k === list.length - 1)) last.text = left.replace(/ $/, "")
      kept.push({ ...part, text })
    } else kept.push({ ...part })
  })
  return kept
}

// The call, such as @here, that a text ends with, and how many of the same come before it. The text in which a person typed
// one keeps it as `typed`, so one that they pasted or saved before stays text.
export function callAt(text, tokens) {
  const token = Object.keys(tokens).find((name) => text.endsWith(tokens[name].label))
  return token && { token, label: tokens[token].label, nth: text.split(tokens[token].label).length - 2 }
}

// The parts with each call that a person typed as the one that the @ menu puts there, where it is a word of its own.
export function called(parts) {
  let before = ""
  return parts.flatMap(({ typed, ...part }) => {
    const start = before
    before += part.text ?? (part.t === "each" ? "\n" : "x")
    if (!typed) return [ part ]
    const texts = part.text.split(typed.label), [ text, rest ] = [ texts.slice(0, typed.nth + 1), texts.slice(typed.nth + 1) ].map((some) => some.join(typed.label))
    if (texts.length < typed.nth + 2 || !startsWord(start + text) || /^[A-Za-z0-9-]/.test(rest)) return [ part ]
    return [ { t: "text", text }, { t: "token", token: typed.token }, { t: "text", text: rest } ]
  })
}

// Whether a word starts behind this text, and not in code, where a call is text for Slack too.
const startsWord = (text) => /(^|[\s\p{Ps}\p{Pi}"'*_~:,;])$/u.test(text) && !/```|`[^\n]*$/.test(text.replace(/```[^]*?```|`[^`\n]+`/g, ""))

// The same flow, whatever the order of its keys.
export function sameFlow(a, b) {
  const sorted = (value) => (Array.isArray(value) ? value.map(sorted)
    : value && typeof value === "object" ? Object.fromEntries(Object.keys(value).sort().map((key) => [ key, sorted(value[key]) ]))
    : value)
  return JSON.stringify(sorted(compact(a))) === JSON.stringify(sorted(compact(b)))
}

export function nextId(flow, prefix) {
  let n = 0
  forSteps(flow, (step) => {
    for (const owner of [ step ].concat(step.cases || [])) {
      const number = /^\D*(\d+)$/.exec(owner.id)
      if (number) n = Math.max(n, Number(number[1]))
    }
  })
  return prefix + (n + 1)
}

export const isEnd = (step) => step.type === "send" || step.type === "route"

// ---------- values ----------

export function kindOf(value) {
  if (value == null) return "null"
  if (Array.isArray(value)) return "list"
  if (typeof value === "object") return "object"
  if (typeof value === "string") return "text"
  if (typeof value === "boolean") return "bool"
  return "number"
}

export const isDate = (value) => (typeof value === "string" || (typeof value === "number" && value >= 1e9)) && Core.seconds(value) != null

// A field's place in the envelope, with * for any item of a list, as the Input tree and the pills share it.
export const norm = (path) => Core.segments(path).map((key) => (/^\d+$/.test(key) ? "*" : key)).join(".")

export const shortPath = (path) => Core.segments(path).filter((key, i) => !(i === 0 && (key === "body" || key === "headers"))).join(".") || "the item"

// The nonce of the markup that the flow writes in this page. A webhook cannot know it, so its text
// never reads as a link or a mention, here or in the payload.
export const NONCE = Array.from(crypto.getRandomValues(new Uint8Array(8)), (byte) => byte.toString(16).padStart(2, "0")).join("")
const MARK = new RegExp(`\u0001${NONCE}:([^\u0001\u0002]*)\u0002`, "g")

export function localTime(at, options = { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) {
  return new Date(at * 1000).toLocaleString("en-US", options)
}

// Destination markup inside a value (a link, a local time) as a reader would see it.
function unmark(value, destination) {
  return value.replace(MARK, (match, markup) => destination.read(markup)
    .map((piece) => (piece.t === "date" ? localTime(piece.at) : piece.t === "link" ? `${piece.text} ↗` : piece.text)).join(""))
}

// A value as a pill or a rule shows it: { text, kind, title }.
export function show(value, destination, max) {
  if (value == null) return { text: "—", kind: "missing", title: "No value for this event" }
  if (Array.isArray(value)) return { text: `${value.length} item${value.length === 1 ? "" : "s"}`, kind: "list", title: JSON.stringify(value, null, 2).slice(0, 600) }
  if (typeof value === "object") return { text: `{${Object.keys(value).length} keys}`, kind: "object", title: JSON.stringify(value, null, 2).slice(0, 600) }
  if (typeof value === "string") {
    const shown = unmark(value, destination)
    if (shown === "") return { text: '""', kind: "missing", title: "Empty text" }
    const line = shown.replace(/\n/g, "⏎ ")
    return { text: line.length > max ? line.slice(0, max - 1) + "…" : line, kind: "text", title: shown }
  }
  return { text: String(value), kind: typeof value === "boolean" ? "bool" : "number", title: String(value) }
}

// The values of "is one of" as a person writes them, with a comma or a line for each. One that would not read back as it is, such
// as "Doe, Jane", stands in quotes, and a quote in it stands there twice.
const PLAIN = /^[^\s,"]([^,\n]*[^\s,])?$/
export const listed = (values) => values.map((value) => (PLAIN.test(value) ? value : `"${value.replaceAll('"', '""')}"`)).join(", ")
export const valuesIn = (text) => [ ...text.matchAll(/"((?:[^"]|"")*)"\s*(?=[,\n]|$)|[^\s,][^,\n]*/g) ].map(([ value, quoted ]) => quoted?.replaceAll('""', '"') ?? value.trimEnd())

// A path joins its keys with dots, so a flow cannot read a key that has a dot or no name, nor any
// field under it. The editor offers none of them.
export const readableKey = (key) => key !== "" && !key.includes(".")

// A pull request of GitHub has more than 500.
const MOST_FIELDS = 2000

// The fields of a value, depth first, with their values, for the field pickers.
export function fieldsOf(value, prefix = "", out = [], depth = 0) {
  if (depth > 5 || out.length > MOST_FIELDS || !value || typeof value !== "object" || Array.isArray(value)) return out
  for (const key of Object.keys(value).filter(readableKey)) {
    const path = prefix ? `${prefix}.${key}` : key
    out.push({ path, value: value[key] })
    fieldsOf(value[key], path, out, depth + 1)
  }
  return out
}
