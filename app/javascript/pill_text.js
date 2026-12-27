// A text with pills in an element that the browser edits. All that is written goes through the browser, so its undo has
// it.

const PILL = ".flow-pill[data-part]"

// The text as postie keeps it: words, line breaks and what each pill stands for. The last line break only holds the last
// line open.
export function partsIn(text) {
  const parts = flatNodes(text).map((node) => {
    if (node.dataset?.part) return JSON.parse(node.dataset.part)

    return { t: "text", text: node.localName === "br" ? "\n" : wordsIn(node) }
  })
  const last = parts.at(-1)
  if (last?.t === "text") last.text = last.text.replace(/\n$/, "")
  return parts
}

// A mention is a word of its own.
export function insertPill(text, caret, html) {
  select(text, caret)
  const isMention = JSON.parse(elementFrom(html).dataset.part).t === "token"
  const before = isMention && !/(^|[\s\p{Ps}\p{Pi}"'*_~,;])$/u.test(wordsBefore(text)) ? " " : ""
  write(`${before}${undoable(html)}${behindPill(text)}`)
}

// The element stays, so what the browser can undo stays true. To write another one in its place would take the line
// break before it away.
export function changePill(pill, html) {
  const other = elementFrom(html)
  for (const { name, value } of [ ...other.attributes ]) pill.setAttribute(name, value)
  pill.replaceChildren(...other.childNodes)
}

export function removePill(pill) {
  const range = document.createRange()
  range.selectNode(pill)
  select(pill.closest("[contenteditable=true]"), range)
  document.execCommand("delete")
}

// What a person pastes or drops.
export function writeAt(text, range, html) {
  select(text, range)
  write(`${html}${endsInPill(html) ? behindPill(text) : ""}`)
}

export function caretAtEnd(text) {
  const range = document.createRange()
  range.selectNodeContents(text)
  if (text.lastChild?.localName === "br") range.setEndBefore(text.lastChild)
  range.collapse(false)
  return range
}

export function select(text, range) {
  text.focus()
  getSelection().removeAllRanges()
  getSelection().addRange(range)
}

// Whether a "/" at the caret would not be a part of a word, of a path or of an address.
export function takesSlash(text) {
  return !/[\p{L}\p{N}/:.<]$/u.test(wordsBefore(text))
}

// The words before the caret, with an x for each pill.
function wordsBefore(text) {
  const range = getSelection().getRangeAt(0).cloneRange()
  range.setStart(text, 0)
  return flatNodes(range.cloneContents()).map((node) => {
    if (node.nodeType === Node.TEXT_NODE) return node.data

    return node.localName === "br" ? "\n" : "x"
  }).join("")
}

// The words, the line breaks and the pills of some HTML, and nothing else that another page had.
export function cleaned(html) {
  const { body } = new DOMParser().parseFromString(html, "text/html")
  const out = document.createElement("div")
  body.querySelectorAll(".Apple-interchange-newline").forEach((line) => line.remove())
  out.append(...plainNodes(body))
  return out.innerHTML
}

// The pill of a field in a list or in the tree of an event.
export function pillOf(row) {
  return pillWith(JSON.stringify({ t: "value", value: { path: row.dataset.path, fns: [] } }), row)
}

export function elementFrom(html) {
  const template = document.createElement("template")
  template.innerHTML = html
  return template.content.firstElementChild
}

// Another page can have a data-part of its own.
function flatNodes(element) {
  return [ ...element.childNodes ].flatMap((node) => {
    if (node.nodeType === Node.TEXT_NODE || node.localName === "br" || node.matches?.(PILL)) return node

    return flatNodes(node)
  })
}

function wordsIn(node) {
  return node.data.replaceAll("\u00a0", " ").replaceAll("\ufeff", "")
}

function plainNodes(element) {
  return flatNodes(element).map((node) => {
    if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.data)
    if (node.localName === "br") return document.createElement("br")

    return pillWith(node.dataset.part, node)
  })
}

// With its value and its name, of which the page shows one. postie draws it anew with its next answer.
function pillWith(part, words) {
  const pill = document.createElement("span")
  pill.className = "flow-pill"
  pill.contentEditable = "false"
  pill.tabIndex = 0
  pill.role = "button"
  pill.dataset.part = part
  pill.append(...[ "pill-value", "pill-name" ].map((name) => {
    const element = document.createElement("span")
    element.className = name
    element.textContent = (words.querySelector(`.${name}`) ?? words).textContent
    return element
  }))
  return pill
}

// A space, since Safari lets nobody type right behind a pill that a script put there, and any browser would write into the
// pill.
function behindPill(text) {
  return isAtEnd(text) ? " <br>" : " "
}

function endsInPill(html) {
  const template = document.createElement("template")
  template.innerHTML = html
  return flatNodes(template.content).at(-1)?.matches?.(PILL)
}

function write(html) {
  document.execCommand("insertHTML", false, html)
}

// An undo in Safari leaves an element that is not editable, unless it is in one that is.
function undoable(html) {
  return `<span>${html}</span>`
}

// Whether only the last <br> follows. A browser takes it away with what it inserts there, and Safari needs it behind a
// pill.
function isAtEnd(text) {
  const range = getSelection().getRangeAt(0).cloneRange()
  range.setEnd(text, text.childNodes.length)
  return !range.toString() && range.cloneContents().querySelectorAll("br").length < 2
}
