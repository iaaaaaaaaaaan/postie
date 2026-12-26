// Writes a flow of steps as JavaScript with the same results, for a person who goes on in code. A filter
// becomes an early return, a Route an if with its else ifs, a text a template, and a For each a map.
// Only the page loads this file. Like core.js it is a classic script, so the tests run it in QuickJS.
(function (root) {
  "use strict"

  const { OPS, FNS, segments } = root.PostieCore
  const json = JSON.stringify

  // ---------- helpers ----------
  // Where plain JavaScript would differ from a flow (null in a text, an emoji cut in two), the code calls
  // one of these, which is printed below it. They come out as they are here, so each needs only the others.

  const HELPERS = {
    text: [ [], function text(value) {
      if (value == null) return ""
      return typeof value === "object" ? JSON.stringify(value) : String(value)
    } ],
    list: [ [], function list(value) {
      if (Array.isArray(value)) return value
      return value == null ? [] : [ value ]
    } ],
    read: [ [], function read(value, path) {
      for (const key of path.split(".")) {
        value = value != null && typeof value === "object" && Object.prototype.hasOwnProperty.call(value, key) ? value[key] : undefined
      }
      return value
    } ],
    contains: [ [ "text" ], function contains(value, part) {
      return Array.isArray(value) ? value.some((item) => text(item) === part) : text(value).includes(part)
    } ],
    isEmpty: [ [], function isEmpty(value) {
      if (value == null || value === "") return true
      return typeof value === "object" && Object.keys(value).length === 0
    } ],
    ifEmpty: [ [ "isEmpty" ], function ifEmpty(value, other) {
      return isEmpty(value) ? other : value
    } ],
    items: [ [ "list" ], function items(value, most, separator, write) {
      const all = list(value), rest = all.length - most
      return [ ...all.slice(0, most).map(write), ...(rest > 0 ? [ `…and ${rest} more` ] : []) ].join(separator)
    } ],
    first: [ [], function first(value, n) {
      return Array.from(value).slice(0, n).join("")
    } ],
    after: [ [], function after(value, part) {
      const at = value.indexOf(part)
      return at < 0 ? value : value.slice(at + part.length)
    } ],
    before: [ [], function before(value, part) {
      const at = value.indexOf(part)
      return at < 0 ? value : value.slice(0, at)
    } ],
    seconds: [ [ "text" ], function seconds(value) {
      let at = NaN
      if (typeof value === "number") {
        at = Math.floor(value < 1e12 ? value : value / 1000)
      } else {
        const iso = /^(\d{4}-\d\d-\d\d)(T\d\d:\d\d(?::\d\d(?:\.\d+)?)?)?(Z|[+-]\d\d:?\d\d)?$/.exec(text(value).trim())
        const zone = iso && (iso[3] ? iso[3].replace(/^([+-]\d\d)(\d\d)$/, "$1:$2") : iso[2] ? "Z" : "")
        if (iso) at = Math.floor(Date.parse(iso[1] + (iso[2] || "") + zone) / 1000)
      }
      return Math.abs(at) <= 8640000000000 ? at : null
    } ],
    formatDate: [ [ "seconds", "text" ], function formatDate(value, style) {
      const at = seconds(value)
      if (at == null) return text(value)
      const iso = new Date(at * 1000).toISOString()
      return style === "date" ? iso.slice(0, 10) : iso.slice(0, 16).replace("T", " ") + " UTC"
    } ],
    timeAgo: [ [ "seconds", "text" ], function timeAgo(value, now) {
      const at = seconds(value)
      if (at == null) return text(value)
      const gap = Math.abs(seconds(now) - at)
      if (gap < 45) return "just now"
      const [ n, unit ] = gap < 2700 ? [ Math.round(gap / 60), "minute" ] : gap < 79200 ? [ Math.round(gap / 3600), "hour" ] : [ Math.round(gap / 86400), "day" ]
      const span = `${n} ${unit}${n === 1 ? "" : "s"}`
      return seconds(now) >= at ? `${span} ago` : `in ${span}`
    } ]
  }

  // ---------- values ----------
  // A piece of code is { code, type }, with the type "text", "number", "any", or "written" by a helper of the destination.

  const ROOTS = [ "body", "headers", "event", "source" ]
  const NAME = /^[A-Za-z_$][\w$]*$/
  const member = (key) => (NAME.test(key) ? "." + key : `[${json(key)}]`)
  // A flow reads only what the JSON has, and never a character of a text. These keys could find more.
  const odd = (key) => /^\d+$/.test(key) || [ Array, String, Number ].some((type) => key in type.prototype)

  // A path as a person writes it. Only body can be anything, so its keys may all be missing.
  function path(from, keys) {
    if (from === "item" || from === "body") return from + keys.map((key) => "?." + member(key).replace(/^\./, "")).join("")
    return from + keys.map((key, k) => (k ? "?." + member(key).replace(/^\./, "") : member(key))).join("")
  }

  function generate(flow, edge) {
    const used = new Set()
    const call = (name, ...args) => {
      for (const needed of HELPERS[name][0]) call(needed)
      used.add(name)
      return `${name}(${args.join(", ")})`
    }
    const asText = ({ code, type }) => (type === "text" ? code : type === "number" ? `String(${code})` : call("text", code))

    const read = (from, keys) => {
      if (from === "input" && !keys.length) return "input"
      if (from === "input" && !ROOTS.includes(keys[0])) return "undefined"
      const [ start, rest ] = from === "input" ? [ keys[0], keys.slice(1) ] : [ from, keys ]
      return rest.some(odd) ? call("read", start, json(rest.join("."))) : path(start, rest)
    }

    const FORMATS = {
      first: (x, f) => call("first", asText(x), Math.max(0, Math.floor(Number(f.n)))),
      line: (x) => `${asText(x)}.trimStart().split(/[\\r\\n]/, 1)[0].trimEnd()`,
      after: (x, f) => (f.find === "" ? asText(x) : call("after", asText(x), json(f.find))),
      before: (x, f) => (f.find === "" ? asText(x) : call("before", asText(x), json(f.find))),
      replace: (x, f) => (f.find === "" ? asText(x) : `${asText(x)}.split(${json(f.find)}).join(${json(f.with)})`),
      upper: (x) => `${asText(x)}.toUpperCase()`,
      lower: (x) => `${asText(x)}.toLowerCase()`,
      count: (x) => `${call("list", x.code)}.length`,
      fallback: (x, f) => call("ifEmpty", x.code, json(f.value)),
      date: (x, f) => (f.style === "relative" ? call("timeAgo", x.code, "event.received_at") : call("formatDate", x.code, json(f.style)))
    }
    const value = (v, from) => v.fns.reduce((x, f) => (FNS[f.fn]
      ? { code: FORMATS[f.fn](x, f), type: FNS[f.fn].out }
      : { code: edge.fns[f.fn].js(x, f, (url) => value(url, from).code, edge.helper), type: "written" }), { code: read(from, segments(v.path)), type: "any" })
    // A value as the message has it. Where a person can type markup, its helper keeps the value a plain text.
    const written = (x) => (x.type === "written" ? x.code : edge.literal ? `${edge.helper}.text(${x.code})` : asText(x))

    // ---------- rules ----------
    // `x === "a"` is the same as `text(x) === "a"`, unless something other than a text reads as "a".
    const plain = (right) => right !== "" && !/^[[{]/.test(right) && ![ "true", "false", String(Number(right)) ].includes(right)
    const sides = {
      "is": (x, r) => `${plain(r) ? x.code : asText(x)} === ${json(r)}`,
      "is not": (x, r) => `${plain(r) ? x.code : asText(x)} !== ${json(r)}`,
      "is one of": (x, r) => `[ ${r.map((one) => json(one)).join(", ")} ].includes(${r.every(plain) ? x.code : asText(x)})`,
      "contains": (x, r) => (x.type === "text" ? `${x.code}.includes(${json(r)})` : call("contains", x.code, json(r))),
      "starts with": (x, r) => `${asText(x)}.startsWith(${json(r)})`,
      "ends with": (x, r) => `${asText(x)}.endsWith(${json(r)})`,
      "greater than": (x, r) => `Number(${x.code}) > ${r}`,
      "less than": (x, r) => `Number(${x.code}) < ${r}`,
      "is empty": (x) => call("isEmpty", x.code),
      "is not empty": (x) => `!${call("isEmpty", x.code)}`,
      "is true": (x) => `${x.code} === true`,
      "is false": (x) => `${x.code} === false`
    }
    const group = ({ rules, match }) => rules.map((rule) => sides[rule.op](value(rule.value, "input"), OPS[rule.op].unary ? null : OPS[rule.op].right(rule.right)))
      .join(match === "any" ? " || " : " && ")

    // ---------- texts ----------

    const inTemplate = (s) => s.replace(/[\\`$]/g, "\\$&").replace(/\n/g, "\\n").replace(/\r/g, "\\r")
    const string = (parts, from) => {
      const pieces = parts.filter((part) => part.t !== "text" || part.text !== "").map((part) => {
        if (part.t === "text") return { text: part.text }
        if (part.t === "token") return { code: `${edge.helper}.mention(${json(part.token)})` }
        if (part.t === "value") return { code: written(value(part.value, from)) }
        const listed = value(part.list, from).code, write = `(item) => ${string(part.parts, "item")}`
        return { code: part.most ? call("items", listed, part.most, json(part.sep), write) : `${call("list", listed)}.map(${write}).join(${json(part.sep)})` }
      })
      if (pieces.every((piece) => piece.text !== undefined)) return json(pieces.map((piece) => piece.text).join(""))
      if (pieces.length === 1) return pieces[0].code
      return "`" + pieces.map((piece) => (piece.text !== undefined ? inTemplate(piece.text) : `\${${piece.code}}`)).join("") + "`"
    }

    // ---------- steps ----------
    // Every way through the lines of a list of steps ends in a return.

    const steps = (list, pad) => {
      const out = []
      for (const step of list) {
        if (step.type === "send") {
          const fields = edge.fields.filter((f) => !f.code && (f.required || (step.fields[f.name] || []).length))
          return [ ...out, `${pad}return { ${fields.map((f) => `${f.name}: ${string(step.fields[f.name] || [], "input")}`).join(", ")} }` ]
        }
        if (step.type === "filter") {
          if (step.rules.length) out.push(`${pad}if (!(${group(step)})) return null`)
          continue
        }
        for (const c of step.cases.filter((one) => one.rules.length)) {
          if (c.label) out.push(`${pad}// ${c.label.replace(/\s+/g, " ")}`)
          out.push(`${pad}if (${group(c)}) {`, ...steps(c.steps, pad + "  "), `${pad}}`)
        }
        return [ ...out, ...steps(step.otherwise, pad) ]
      }
      return [ ...out, `${pad}return null` ]
    }

    const lines = steps(flow.steps, "")
    if (used.size) lines.push("", "// Helpers", ...[ ...used ].map((name) => HELPERS[name][1].toString().replace(/^ {4}/gm, "")))
    return lines.join("\n") + "\n"
  }

  root.PostieCodegen = { generate, path: (value) => path(segments(value)[0], segments(value).slice(1)) }
})(globalThis)
