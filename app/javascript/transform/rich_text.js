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
  const MOST = 50_000 // characters. No kind takes a message this long.
  const STYLES = { "*": "bold", "_": "italic", "~": "strike", "`": "code" }
  const ATOM = "\u0001" // where a piece of a helper is, while the typed styles are read

  const utc = (at) => new Date(at * 1000).toISOString().slice(0, 16).replace("T", " ") + " UTC"
  const web = (url) => /^https?:\/\/[^/\s]/i.test(url)

  // The texts and the pieces of a string, in order. A text of more than MOST characters keeps more than MOST of them.
  function split(string, nonce) {
    const typed = (part) => part.slice(0, 2 * MOST + 2).replace(/[\u0001\u0002]/g, "").replace(/\r\n?/g, "\n")
    const parts = string.includes(ATOM) ? string.split(new RegExp(`\u0001${nonce}:([^\u0001\u0002]*)\u0002`)) : [ string ]
    return parts.map((part, k) => (k % 2 ? JSON.parse(part) : typed(part))).filter((part) => part !== "")
  }

  // Of texts and pieces that have more than MOST characters together, those up to `most`, and to the end of that line,
  // where the typed styles close, and whom the rest mentions. Or nothing, when they have not.
  function startOf(parts, most) {
    const lengthOf = (part) => (typeof part === "string" ? part : part.text).length
    if (parts.reduce((n, part) => n + lengthOf(part), 0) <= MOST) return null
    let size = 0, open = true
    return parts.filter((part) => {
      const kept = open || part.t === "mention"
      size += lengthOf(part)
      if (size > most && typeof part === "string" && part.includes("\n")) open = false
      return kept
    })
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

  // The pieces of a text, and whether they are the `whole` of it. Of one with more than MOST characters, a kind that takes
  // `most` gets only the start.
  function parse(value, nonce, most = MOST) {
    const all = split(text(value), nonce), start = startOf(all, 2 * most), parts = start || all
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
    return { pieces: pieces.flatMap(linked), whole: !start }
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

  // Whether a place is inside what a person sees as one character: between the halves of an emoji, before a mark or a
  // part that joins the character before it, after one that joins the next, or between the two letters of a flag.
  const JOINED = /^[\p{M}\p{Emoji_Modifier}\u0e33\u0eb3\u1160-\u11ff\u200c\u200d\ud7b0-\ud7fb\uff9e\uff9f\u{e0020}-\u{e007f}]/u
  const JOINS = /[\ud800-\udbff\u200d\u094d\u09cd\u0acd\u0b4d\u0c4d\u0d4d\u1100-\u115f\ua960-\ua97c]/
  const FLAG = /^\p{Regional_Indicator}/u, HALF_A_FLAG = /(?:^|\P{Regional_Indicator})\p{Regional_Indicator}(?:\p{Regional_Indicator}{2})*$/u
  function inside(string, at) {
    const next = string.slice(at, at + 2)
    return at > 0 && (JOINS.test(string[at - 1]) || JOINED.test(next) || (FLAG.test(next) && HALF_A_FLAG.test(string.slice(0, at))))
  }

  // The first n characters of a text, or fewer, so that no character and no URL is cut in half.
  function start(string, n) {
    const urls = [ ...string.slice(0, n + 8).matchAll(new RegExp(URL_IN_TEXT, "gi")) ]
    const url = urls.find((match) => match.index < n && match.index + trimmed(match[0]).length > n)
    let end = url ? url.index : n
    while (inside(string, end)) end--
    return string.slice(0, end).trimEnd()
  }

  // A text of at most `most` characters.
  const cut = (string, most) => (string.length > most ? `${start(string, most - 1)}…` : string)

  const say = (string) => ({ t: "text", text: string })
  const asText = ({ bold, italic, strike, code, text: string }) => ({ ...say(string), bold, italic, strike, code })
  // In the style of what is before it, since not every kind ends a style right before a "…".
  const ended = (pieces) => [ ...pieces, { ...asText(pieces[pieces.length - 1] || say("")), text: "…", code: undefined } ]

  // The start of pieces that are too long, in at most `most` of what `size` counts: characters, with the URL of a link.
  // A text is cut, a link leaves its label, and no other piece is cut.
  function shorten(pieces, most, size = (some) => plain(some).length) {
    const out = [], queue = [ ...pieces ], dots = size([ say("…") ])
    let room = most - dots
    while (queue.length) {
      const piece = queue.shift(), own = size([ piece ])
      if (own <= room) {
        out.push(piece)
        room -= own
        continue
      }
      if (piece.t === "link" && piece.text !== piece.href) {
        queue.unshift(...linked(asText(piece)))
        continue
      }
      const end = (n) => ({ ...asText(piece), text: `${start(piece.text, n)}…` })
      let low = 0, high = piece.t === "text" ? Math.min(room, piece.text.length) : 0
      for (let n = high; low < high; n = Math.ceil((low + high) / 2)) {
        if (size([ end(n) ]) <= room + dots) low = n
        else high = n - 1
      }
      return low > 0 && end(low).text !== "…" ? [ ...out, end(low) ] : ended(out)
    }
    return out
  }

  // Whom these pieces mention and the others do not, up to a number that fits every kind.
  const NAMED = 20
  function mentioned(pieces, already = []) {
    const known = new Set(already.filter((piece) => piece.t === "mention").map((piece) => piece.id))
    return pieces.filter((piece) => piece.t === "mention" && !known.has(piece.id) && known.add(piece.id)).slice(0, NAMED).flatMap((piece) => [ say(" "), piece ])
  }

  // The start of a message that is too long, and whom the rest mentions, since nothing else would tell them.
  function fit(pieces, most, size) {
    const people = mentioned(pieces), none = size([])
    const short = shorten(pieces, most - size(people), (some) => size(some) - none)
    return [ ...(short[short.length - 1].text.endsWith("…") ? short : ended(short)), ...mentioned(people, short) ]
  }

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
    return level(pieces, [ "bold", "italic", "strike" ].filter((style) => pieces.some((piece) => piece[style])))
  }

  // As a reader sees the pieces, and as a text that has no markup says them.
  const visible = (pieces) => pieces.map((piece) => piece.text).join("")
  const plain = (pieces) => pieces.map((piece) => (piece.t === "link" && piece.text !== piece.href ? `${piece.text} (${piece.href})` : piece.text)).join("")

  // A value that is a name and not a text to read, such as a label: one line, and no style in it. `read` can say what
  // a value of the event means in it.
  const line = (value, nonce, read = (string) => string) => split(text(value), nonce).map((part) => (typeof part === "string" ? part : read(part.text))).join("").replace(/\s+/g, " ").trim()

  root.PostieRichText = { MOST, helpers, parse, line, lines, trim, say, cut, shorten, fit, mentioned, write, visible, plain, utc }
})(globalThis)
