// A text with pills in an element that the browser edits. All that is written goes through the browser, so its undo has
// it.
//
// A place in a text is how many letters, line breaks and pills stand before it. So it is still there when postie has
// drawn the text again, and it is never inside a pill, where nobody can write.

const PILL = ".flow-pill[data-part]"

export const END = { start: Infinity, end: Infinity }

// The text as postie keeps it: words, line breaks and what each pill stands for.
export function partsIn(text) {
  return nodesOf(text).map((node) => {
    if (node.dataset?.part) return JSON.parse(node.dataset.part)

    return { t: "text", text: node.localName === "br" ? "\n" : wordsIn(node) }
  })
}

// Its letters, line breaks and pills, one by one.
export function unitsOf(text) {
  return unitsIn(nodesOf(text))
}

// A caret in a pill is behind it. A selection that begins with one of its letters has it.
export function placeOf(text, { startContainer, startOffset, endContainer, endOffset }) {
  const start = lengthUpTo(text, startContainer, startOffset)
  const end = lengthUpTo(text, endContainer, endOffset)
  const hasPill = start < end && pillAround(startContainer) && startOffset < (startContainer.length ?? 1)
  return { start: hasPill ? start - 1 : start, end }
}

// Where the caret is, or nothing while it is elsewhere.
export function placeIn(text) {
  const selection = getSelection()
  const range = selection.rangeCount && selection.getRangeAt(0)
  if (range && text.contains(range.commonAncestorContainer)) return placeOf(text, range)
}

export function placeBehind(text, pill) {
  const range = document.createRange()
  range.setStartAfter(pill)
  return placeOf(text, range)
}

export function goTo(text, place) {
  const { start, end } = within(text, place)
  HTMLElement.prototype.focus.call(text) // own_field_controller.js holds back the other one for a moment.
  getSelection().setBaseAndExtent(...pointAt(text, start), ...pointAt(text, end))
}

// Puts some HTML in this place, as one step of the undo. Some of what stands beside it goes along. Without that, Chrome
// and Safari each add or take away a line break beside a pill, and Safari also loses letters there.
export function write(text, place, html) {
  const { start, end } = within(text, place)
  const units = unitsOf(text)
  const first = firstAlong(units, start)
  const last = lastAlong(units, first, end)
  const endsLine = [ undefined, "\n" ].includes(units[last])
  const before = htmlIn(text, { start: first, end: start })
  const behind = htmlIn(text, { start: end, end: last })

  goTo(text, { start: first, end: last })
  document.execCommand("insertHTML", false, `${before}${html}${behind}${endsLine ? "<br>" : ""}`)

  const now = start + unitsFrom(html).length
  goTo(text, { start: now, end: now })
}

export function htmlIn(text, { start, end }) {
  const range = document.createRange()
  range.setStart(...pointAt(text, start))
  range.setEnd(...pointAt(text, end))
  return htmlOf(flatNodes(range.cloneContents()))
}

// What a person pastes or drops. A pill at its end brings a space, for the next word.
export function insert(text, place, html) {
  write(text, place, isPill(unitsFrom(html).at(-1)) ? `${html} ` : html)
}

// A mention is a word of its own.
export function insertPill(text, place, html) {
  const isMention = JSON.parse(elementFrom(html).dataset.part).t === "token"
  const before = unitBefore(text, place)
  const needsSpace = isMention && before && !/^[\s\p{Ps}\p{Pi}"'*_~,;]$/u.test(before)
  insert(text, place, `${needsSpace ? " " : ""}${withRoom(html)}`)
}

// The element stays, so what the browser can undo stays true. Its words stay where they are the same, and with them the
// selection.
export function changePill(pill, html) {
  const other = elementFrom(html)
  if (pill.isEqualNode(other)) return

  for (const { name, value } of [ ...other.attributes ]) pill.setAttribute(name, value)
  pill.replaceChildren(...other.childNodes)
}

export function removePill(pill) {
  const text = pill.closest("[contenteditable=true]")
  const { end } = placeBehind(text, pill)
  write(text, { start: end - 1, end }, "")
}

// Readies a text that postie drew for the place of the one on the page, whose pills get its values. Where it says the
// same, it takes over the elements of the page. So nothing is drawn anew that the undo knows, and each place stays.
export function matchDrawn(text, drawn) {
  const others = [ ...drawn.querySelectorAll(PILL) ]
  for (const pill of text.querySelectorAll(PILL)) {
    const index = others.findIndex((other) => fieldOf(other) === fieldOf(pill))
    if (index >= 0) changePill(pill, others.splice(index, 1)[0].outerHTML)
  }

  if (sentenceOf(text) === sentenceOf(drawn)) drawn.replaceChildren(...text.cloneNode(true).childNodes)
}

export function pillAround(node) {
  return (node?.nodeType === Node.TEXT_NODE ? node.parentElement : node)?.closest(PILL)
}

// Whether a "/" there would not be a part of a word, of a path or of an address.
export function takesSlash(text, place) {
  const before = unitBefore(text, place)
  return !isPill(before) && !/^[\p{L}\p{N}/:.<]$/u.test(before)
}

// The words, the line breaks and the pills of some HTML, and nothing else that another page had.
export function cleaned(html) {
  const { body } = new DOMParser().parseFromString(html, "text/html")
  body.querySelectorAll(".Apple-interchange-newline").forEach((line) => line.remove())
  return htmlOf(plainNodes(body))
}

// The pill of a field in a list or in the tree of an event.
export function pillOf(row) {
  return pillWith(JSON.stringify({ t: "value", value: { path: row.dataset.path, fns: [] } }), row)
}

export function elementFrom(html) {
  return templateFrom(html).firstElementChild
}

// The last line break only holds the last line open, so nobody wrote it, and nothing stands behind it.
function nodesOf(text) {
  const nodes = flatNodes(text)
  return nodes.at(-1)?.localName === "br" ? nodes.slice(0, -1) : nodes
}

function unitsFrom(html) {
  return unitsIn(flatNodes(templateFrom(html)))
}

function unitsIn(nodes) {
  return nodes.flatMap((node) => {
    if (node.nodeType === Node.TEXT_NODE) return node.data.split("")

    return node.localName === "br" ? "\n" : `\0${fieldOf(node)}\0`
  })
}

function isPill(unit) {
  return unit?.length > 1
}

function unitBefore(text, place) {
  return unitsOf(text).slice(0, place.start).at(-1)
}

// What a pill stands for. The text for the items of a list is not in the pill but in a field of its own.
function fieldOf({ dataset }) {
  const { t: type, list } = JSON.parse(dataset.part)
  return type === "each" ? list.path : dataset.part
}

// Without the space behind a pill that ends a line, which postie does not keep.
function sentenceOf(text) {
  const words = unitsOf(text).join("").replaceAll("\u00a0", " ").replaceAll("\ufeff", "")
  return words.replace(/(\0[^\0]+\0) (?=\n|$)/g, "$1")
}

function within(text, { start, end }) {
  const { length } = unitsOf(text)
  return { start: Math.min(start, length), end: Math.min(end, length) }
}

// Before a pill, also the pills right before that one and the line break before them.
function firstAlong(units, start) {
  if (!isPill(units[start])) return start

  let first = start
  while (isPill(units[first - 1])) first -= 1
  return units[first - 1] === "\n" ? first - 1 : first
}

// The pills right behind it with one letter, or the rest of a line that is joined to another one. When an answer moves
// the text, Chrome forgets the steps of its undo, but for one that ends with a pill, and that one would then take back
// what a person wrote since.
function lastAlong(units, first, end) {
  const joinsLines = units.slice(first, end).includes("\n")
  const goesAlong = (at) => joinsLines || isPill(units[at]) || isPill(units[at - 1])
  let last = end
  while (last < units.length && units[last] !== "\n" && goesAlong(last)) last += 1
  return last
}

function lengthUpTo(text, node, offset) {
  const range = document.createRange()
  range.setStart(text, 0)
  range.setEnd(node, offset)
  return unitsIn(flatNodes(range.cloneContents())).length
}

function pointAt(text, place) {
  let rest = place
  for (const node of flatNodes(text)) {
    const length = node.data?.length ?? 1
    if (node.data !== undefined && rest <= length) return [ node, rest ]
    if (rest === 0) return [ node.parentNode, [ ...node.parentNode.childNodes ].indexOf(node) ]

    rest -= length
  }
  return [ text, text.childNodes.length ]
}

function htmlOf(nodes) {
  const out = document.createElement("div")
  out.append(...nodes.map((node) => node.matches?.(PILL) ? elementFrom(withRoom(node.outerHTML)) : node))
  return out.innerHTML
}

function templateFrom(html) {
  const template = document.createElement("template")
  template.innerHTML = html
  return template.content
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

// As postie draws it, or a browser would let nobody write between two pills or before one that begins a line. It has a
// class, since a browser leaves out an element that says nothing.
function withRoom(html) {
  return `<span class="pill-room">${html}</span>`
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
