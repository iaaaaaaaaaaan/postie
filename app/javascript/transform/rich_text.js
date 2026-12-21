// A message as every kind of chat shares it: a text in which a person types *bold*, _italic_, ~struck~ and
// `code`, with the links, times, mentions and values that the helpers add. Each kind writes its pieces in a
// syntax of its own (edges.js), so a flow that moves to another kind says the same there.
//
//   Piece = { t: "text", text } | { t: "link", href, text } | { t: "date", at, text } | { t: "mention", id, text }
//           and bold, italic, strike or code, when it has that style
//
// A helper puts its piece into the text as JSON, in a marker with the nonce of this run. No webhook knows the
// nonce, so whatever it writes stays text. Like core.js, this is a classic script.
(function (root) {
  "use strict"

  const { text, seconds } = root.PostieCore
  const STYLES = { "*": "bold", "_": "italic", "~": "strike", "`": "code" }
  const ATOM = "\u0001" // where a piece of a helper is, while the typed styles are read

  const utc = (at) => new Date(at * 1000).toISOString().slice(0, 16).replace("T", " ") + " UTC"
  const web = (url) => /^https?:\/\/[^/\s]/i.test(url)

  // The texts and the pieces of a string, in order.
  function split(string, nonce) {
    const pattern = new RegExp(`\u0001${nonce}:([^\u0001\u0002]*)\u0002`)
    return string.split(pattern).map((part, k) => (k % 2 ? JSON.parse(part) : part.replace(/[\u0001\u0002]/g, "").replace(/\r\n?/g, "\n"))).filter((part) => part !== "")
  }

  // ---------- the helpers ----------

  // `find` gives the id of the person who has a name, or null.
  function helpers(nonce, find) {
    const put = (piece) => `\u0001${nonce}:${JSON.stringify(piece)}\u0002`
    const literal = (value) => split(text(value), nonce).map((part) => put(typeof part === "string" ? { t: "text", text: part } : part)).join("")
    const plain = (value) => split(text(value), nonce).map((part) => (typeof part === "string" ? part : part.text)).join("")
    return {
      text: literal,
      link(url, label) {
        const href = plain(url).trim(), shown = plain(label).replace(/\s+/g, " ").trim()
        return web(href) ? put({ t: "link", href: href.replace(/\s/g, "%20"), text: shown || href }) : literal(shown || href)
      },
      date(value) {
        const at = seconds(value)
        return at == null ? literal(value) : put({ t: "date", at, text: utc(at) })
      },
      person(value) {
        const name = plain(value).trim(), id = find(name)
        return id == null ? literal(name) : put({ t: "mention", id, text: `@${name.replace(/^@/, "")}` })
      }
    }
  }

  // ---------- from a text to its pieces ----------

  // A URL in a text ends before the marks that end a sentence, and before a ) that it did not open.
  const URL_IN_TEXT = "https?:\\/\\/[^\\s<>\"]+"
  function trimmed(url) {
    const brackets = url.includes("(")
    let end = url.length
    while (".,:;!?'*_~`]}".includes(url[end - 1]) || (url[end - 1] === ")" && !brackets)) end--
    return url.slice(0, end)
  }

  // Where the typed styles start and end. A style opens before a character and not inside a word, and closes
  // after a character on the same line and not before a word. ** and ~~ mean the same as * and ~.
  function switches(string) {
    const special = new RegExp(`${URL_IN_TEXT}|[*_~\`\n]`, "gi")
    const space = (c) => c === undefined || /\s/.test(c), word = (c) => c !== undefined && /[A-Za-z0-9]/.test(c)
    const found = []
    let open = {}
    for (let match = special.exec(string); match; match = special.exec(string)) {
      const c = match[0], at = match.index
      if (c === "\n") { open = {}; continue }
      if (!STYLES[c]) { special.lastIndex = at + trimmed(c).length; continue }
      let size = 1
      while (string[at + size] === c) size++
      special.lastIndex = at + size
      if (size > (c === "*" || c === "~" ? 2 : 1)) continue
      const key = c + size, after = string[at + size]
      if (open[key] && !space(string[at - 1]) && !word(after)) {
        found.push(open[key], { at, size, style: STYLES[c], on: false })
        const from = open[key].at
        for (const other of Object.keys(open)) if (open[other].at >= from) delete open[other]
      } else if (!open[key] && !open["`1"] && !space(after) && !word(string[at - 1])) {
        open[key] = { at, size, style: STYLES[c], on: true }
      }
    }
    return found.sort((a, b) => a.at - b.at)
  }

  // A piece of text as it is, with its bare URLs as links.
  function linked(piece) {
    if (piece.t !== "text" || piece.code) return [ piece ]
    const out = [], urls = new RegExp(URL_IN_TEXT, "gi")
    const add = (one) => { if (one.text) out.push(Object.assign({}, piece, one)) }
    let at = 0
    for (let match = urls.exec(piece.text); match; match = urls.exec(piece.text)) {
      const href = trimmed(match[0])
      if (!web(href)) continue
      add({ text: piece.text.slice(at, match.index) })
      add({ t: "link", href, text: href })
      at = match.index + href.length
    }
    add({ text: piece.text.slice(at) })
    return out
  }

  // The pieces of a text, or null for one of more than `most` characters, which no kind takes.
  function parse(value, nonce, most) {
    const parts = split(text(value), nonce)
    if (parts.reduce((n, part) => n + (typeof part === "string" ? part : part.text).length, 0) > most) return null

    const atoms = parts.filter((part) => typeof part !== "string")
    const string = parts.map((part) => (typeof part === "string" ? part : ATOM)).join("")
    const pieces = []
    let styles = [], started = null
    const add = (piece) => {
      const last = pieces[pieces.length - 1]
      const one = styles.includes("code") ? { t: "text", text: piece.text, code: true } : Object.assign({}, piece, ...styles.map((style) => ({ [style]: true })))
      // Neighbours in one style are one text, so a URL can be typed up to the value that ends it.
      if (last && last.t === "text" && one.t === "text" && started === styles) last.text += one.text
      else pieces.push(one)
      started = styles
    }
    const take = (from, to) => string.slice(from, to).split(ATOM).forEach((typed, k) => {
      if (k) add(atoms.shift())
      if (typed) add({ t: "text", text: typed })
    })
    let at = 0
    for (const change of switches(string)) {
      take(at, change.at)
      styles = change.on ? [ ...styles, change.style ] : styles.filter((style) => style !== change.style)
      at = change.at + change.size
    }
    take(at)
    return pieces.flatMap(linked)
  }

  // ---------- lines ----------

  // The pieces of each line of a message. Only a text breaks a line.
  function lines(pieces) {
    const out = [ [] ]
    for (const piece of pieces) {
      const parts = piece.t === "text" ? piece.text.split("\n") : [ piece.text.replace(/\s+/g, " ") ]
      parts.forEach((string, k) => {
        if (k) out.push([])
        if (string) out[out.length - 1].push(Object.assign({}, piece, { text: string }))
      })
    }
    return out
  }

  const trim = (line) => line.map((piece, k) => {
    if (piece.t !== "text") return piece
    const start = k === 0 ? piece.text.trimStart() : piece.text
    return Object.assign({}, piece, { text: k === line.length - 1 ? start.trimEnd() : start })
  })

  // A text of at most `most` characters, without half of an emoji at its end.
  const cut = (string, most) => (string.length > most ? `${string.slice(0, Math.max(0, most - 1)).replace(/[\uD800-\uDBFF]$/, "").trimEnd()}…` : string)

  // A line in at most `most` characters, and the URL of a link counts. Where the line ends early, a text is cut, a
  // link leaves its label, and no other piece is cut.
  function shorten(line, most) {
    const out = [], queue = [ ...line ]
    for (let room = most; queue.length;) {
      const piece = queue.shift(), size = plain([ piece ]).length
      if (size <= room) {
        out.push(piece)
        room -= size
      } else if (piece.t === "link" && piece.text !== piece.href) {
        queue.unshift(...linked(asText(piece)))
      } else {
        out.push(Object.assign(asText(piece), { text: piece.t === "text" ? cut(piece.text, room) : "…" }))
        break
      }
    }
    return out
  }
  const asText = ({ bold, italic, strike, code, text: string }) => ({ t: "text", text: string, bold, italic, strike, code })

  // ---------- from the pieces to the syntax of a kind ----------

  // `syntax` has a function for each type of piece and for code, and what goes around each other style. Code for which
  // it gives null, such as one of several lines, goes out as the text that it would be without that style. The markup
  // goes around the characters of one line, since few kinds take a space or a new line right inside it.
  function write(pieces, syntax) {
    const around = (string, [ open, close = open ]) => string.split("\n").map((line) => {
      const inner = line.trim()
      return inner && line.slice(0, line.length - line.trimStart().length) + open + inner + close + line.slice(line.trimEnd().length)
    }).join("\n")
    const written = (piece) => syntax[piece.t](piece)
    const code = (piece) => syntax.code(piece.text) || linked({ t: "text", text: piece.text }).map(written).join("")
    const level = (list, styles) => {
      if (!styles.length) return list.map((piece) => (piece.code ? code(piece) : written(piece))).join("")
      const [ style, ...rest ] = styles
      let out = ""
      for (let from = 0, to = 0; from < list.length; from = to) {
        while (to < list.length && Boolean(list[to][style]) === Boolean(list[from][style])) to++
        const inner = level(list.slice(from, to), rest)
        out += list[from][style] ? around(inner, syntax[style]) : inner
      }
      return out
    }
    return level(pieces, [ "bold", "italic", "strike" ])
  }

  // As a reader sees the pieces, and as a text that has no markup says them.
  const visible = (pieces) => pieces.map((piece) => piece.text).join("")
  const plain = (pieces) => pieces.map((piece) => (piece.t === "link" && piece.text !== piece.href ? `${piece.text} (${piece.href})` : piece.text)).join("")

  // A value that is a name and not a text to read, such as a label: one line, and no style in it. `read` can say what
  // a value of the event means in it.
  const line = (value, nonce, read = (string) => string) => split(text(value), nonce).map((part) => (typeof part === "string" ? part : read(part.text))).join("").replace(/\s+/g, " ").trim()

  root.PostieRichText = { helpers, parse, line, lines, trim, cut, shorten, write, visible, plain, utc }
})(globalThis)
