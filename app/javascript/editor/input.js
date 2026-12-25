// The Input pane: examples of each kind of event of the source with the result of each, and the selected event.
import { h, icon, button, codeBlock, mark, tabs, keepFocus, after } from "editor/dom"
import { kindOf, readableKey } from "editor/model"
import { tooLarge } from "editor/kinds"
import { best, rows } from "editor/examples"

const MARKS = {
  send: [ "sends", "Sends" ],
  skip: [ "skipped", "Skips" ],
  error: [ "failed", "Fails" ]
}
const ROOTS = [ "body", "headers", "event", "source" ]

export class InputPane {
  constructor(editor, element) {
    this.editor = editor
    this.element = element
    this.header = element.querySelector(".editor-pane-header") // with the source, which stays where it is
    this.view = "tree"
    this.expanded = new Set([ "body", "headers" ])
    element.addEventListener("pointerover", (e) => {
      const row = e.target.closest(".tree-row")
      if (row) editor.linkFromTree(row.dataset.path)
    })
    element.addEventListener("pointerleave", () => editor.unlink())
    this.sizes = new ResizeObserver(() => this.cut())
    this.sizes.observe(element)
  }

  destroy() {
    this.sizes.disconnect()
  }

  // A render makes the buttons anew, so the one that had the keyboard goes by its text.
  render() {
    const pressed = this.element.querySelector(".tabs")?.contains(document.activeElement) && document.activeElement.textContent
    const { state } = this.editor
    const some = state.events.length > 0
    const scrolled = this.list?.scrollTop
    this.list = null
    after(this.header,
      state.loading ? h("p", { class: "note editor-note", text: "Loading the recent events…" })
        : state.failed ? h("p", { class: "note editor-note", text: "postie could not load the recent events. Reload the page to try again." })
        : !this.editor.hasSource ? h("p", { class: "note editor-note", text: "Choose a source, and its events appear here." })
        : some ? this.events() : this.empty())
    if (some) {
      this.envelopeBox = h("div", { class: "editor-scroll editor-envelope", tabindex: "0", role: "region", "aria-label": "Selected event" })
      this.element.append(
        h("div", { class: "editor-section-header" },
          h("h3", { class: "label", text: "Selected event" }),
          tabs({ "aria-label": "Show the event as" }, [ [ "tree", "Tree" ], [ "json", "JSON" ] ], this.view, (view) => { this.view = view; this.render() })),
        this.envelopeBox)
      this.paintEnvelope()
      if (scrolled !== undefined) this.list.scrollTop = scrolled
      if (pressed) [ ...this.element.querySelectorAll(".tab") ].find((button) => button.textContent === pressed)?.focus({ preventScroll: true })
    }
  }

  events() {
    this.list = h("div", { class: "editor-scroll editor-events", tabindex: "0", role: "region", "aria-label": "Recent events" })
    this.drawEvents()
    return this.list
  }

  // Each kind as a row that opens its examples, and the events without a kind as rows of their own.
  drawEvents() {
    if (!this.list) return
    const { state } = this.editor
    this.kinds = []
    this.rows = []
    const kinds = state.groups.filter(({ topic, events }) => topic && events.length)
    const others = state.groups.find(({ topic }) => !topic)
    keepFocus(() => this.list.querySelectorAll("button"), () => this.list.replaceChildren(
      ...[ tooLarge(state.groups) ].filter(Boolean).map((text) => h("p", { class: "note editor-note", text })),
      h("ul", null, kinds.map((group) => h("li", null, this.kind(group), group.open && h("ul", { class: "editor-examples" }, this.examples(group)))), others && this.examples(others))), { preventScroll: true })
    this.paintResults()
  }

  // A press shows what the flow does with this kind, so it selects the newest event that passes, or else the newest.
  kind(group) {
    const { editor } = this
    const marks = h("span", { class: "editor-marks" })
    const press = () => {
      if (group.open) return editor.close(group)
      if (editor.groupOf(editor.selectedEvent()) !== group) editor.select(best(group.events, (input) => editor.passes(input)))
      editor.open(group)
    }
    const row = h("button", { type: "button", class: "editor-event", "aria-expanded": String(group.open === true), onclick: press },
      icon(group.open ? "chevron_down" : "chevron_right"), h("span", { class: "editor-event-text" }, h("strong", { class: "editor-event-name", text: group.topic })), marks)
    this.kinds.push({ group, row, marks })
    return row
  }

  // The button for older ones stands where they go, which is above an event that is kept in sight.
  examples(group) {
    const { first, more, kept } = rows(group)
    return [
      ...first.map((input) => h("li", null, this.example(input, group.topic))),
      more && h("li", { class: "editor-older" }, button(group.loading ? "Loading…" : "Show older", { "data-older": group.topic || "", onclick: () => this.editor.showOlder(group) })),
      kept && h("li", null, this.example(kept, group.topic))
    ].filter(Boolean)
  }

  example(input, topic) {
    const { id, received_at: receivedAt } = input.event
    const at = new Date(receivedAt)
    const marks = h("span", { class: "editor-marks" })
    const name = apart(this.editor.nameOf(input), topic)
    const row = h("button", { type: "button", class: "editor-event", "data-event": id, onclick: () => this.editor.select(input) },
      marks,
      h("span", { class: "editor-event-text" },
        h("span", { class: name ? "editor-event-name" : "editor-mono", text: name || `#${id}` }),
        h("span", { class: "note editor-event-meta", title: at.toLocaleString("en-US", { dateStyle: "full", timeStyle: "long" }), text: name ? `#${id} ${shortTime(at)}` : shortTime(at) })))
    this.rows.push({ input, row, marks })
    return row
  }

  // The result of each event and the selected row, after a run or a pick. A kind whose examples differ has the mark of each.
  paintResults() {
    if (!this.rows) return
    const { state } = this.editor
    const selected = this.editor.selectedEvent()
    const results = new Map(state.events.map((input, i) => [ input, state.results[i]?.status ]))
    for (const { input, row, marks } of this.rows) {
      marks.replaceChildren(...marksOf([ results.get(input) ]))
      row.setAttribute("aria-current", String(input === selected))
    }
    for (const { group, row, marks } of this.kinds) {
      marks.replaceChildren(...marksOf(group.events.map((input) => results.get(input))))
      row.setAttribute("aria-current", String(!group.open && group.events.includes(selected)))
    }
  }

  // The list ends in the middle of a row, so a person sees that there is more. That is up to the height of the pane and to the
  // events that came first, and not to what a person opens later, or a press in the list would move what is below it.
  cut() {
    const { element, list } = this
    element.style.removeProperty("--events")
    if (!list || list.scrollHeight <= list.clientHeight) return
    const { top, bottom } = list.getBoundingClientRect()
    const rows = [ ...list.querySelectorAll(".editor-event, .editor-older") ].map((row) => row.getBoundingClientRect())
    const half = Math.min(...rows.map(({ height }) => height)) / 2 // of one with a single line
    const end = rows.map((row) => row.top + half).reduce((a, b) => (Math.abs(b - bottom) < Math.abs(a - bottom) ? b : a))
    element.style.setProperty("--events", `${Math.round(end - top)}px`)
  }

  // Scrolls the list alone, by as little as shows the selected event with the others of its kind. Returns its row.
  reveal() {
    const row = this.list?.querySelector("[aria-current=true]")
    if (!row) return null
    for (const element of [ row.closest(".editor-events > ul > li"), row ]) {
      const [ box, at ] = [ this.list, element ].map((one) => one.getBoundingClientRect())
      this.list.scrollTop += Math.min(at.top - box.top, Math.max(0, at.bottom - box.bottom))
    }
    return row
  }

  empty() {
    const { state } = this.editor
    const missed = tooLarge(state.groups)
    return h("div", { class: "note editor-empty" },
      h("p", null, h("strong", { text: missed ? "No events to show" : state.none })),
      missed && h("p", { text: missed }),
      h("p", { text: `${this.howToGetOne(missed)} Its events will appear here, and the flow runs on each of them.` }),
      state.hookUrl && codeBlock("Webhook URL", state.hookUrl))
  }

  howToGetOne(smaller) {
    const { hookUrl, sourceName } = this.editor.state
    return hookUrl ? `Send a ${smaller ? "smaller " : ""}webhook to the URL of ${sourceName}.` : `postie watches a URL for ${sourceName}. Send the newest item from the page of the source, or wait for a new one.`
  }

  // A toggle that had the keyboard goes by the field it opens.
  paintEnvelope() {
    if (!this.envelopeBox) return
    const toggled = this.envelopeBox.contains(document.activeElement) && document.activeElement.closest(".tree-row")?.dataset.path
    const input = this.editor.selectedEvent()
    if (this.view === "json") {
      this.envelopeBox.replaceChildren(h("pre", { class: "editor-json", text: JSON.stringify(input, null, 2) }))
      return
    }
    const row = (key, value, path, readable = true) => {
      const kind = kindOf(value)
      const branch = kind === "list" || kind === "object"
      const open = this.expanded.has(path)
      const toggle = branch
        ? h("button", { type: "button", class: "tree-toggle", "aria-expanded": String(open), "aria-label": `${open ? "Collapse" : "Expand"} ${path}`, onclick: () => { open ? this.expanded.delete(path) : this.expanded.add(path); this.paintEnvelope() } }, icon(open ? "chevron_down" : "chevron_right"))
        : h("span", { class: "tree-spacer" })
      const item = h("li", null, h("div", { class: "tree-row", "data-path": path },
        toggle,
        h("span", { class: "tree-key", "data-path": path, draggable: readable && "true", ondragstart: readable && ((e) => this.editor.dragField(e, path)),
          title: readable ? `Drag ${path} into a Send text, onto a filter or a case, or onto a Route` : "A flow cannot read a key that has a dot or no name, or the fields under it" }, key),
        h("span", { class: `tree-value tree-value-${kind}`, text: preview(value) })))
      if (branch && open) {
        const keys = kind === "list" ? value.slice(0, 20).map((_, i) => String(i)) : Object.keys(value)
        item.append(h("ul", null, keys.map((k) => row(k, value[k], `${path}.${k}`, readable && readableKey(k)))))
      }
      return item
    }
    this.envelopeBox.replaceChildren(h("ul", { class: "tree" }, ROOTS.map((key) => row(key, input[key], key))))
    if (toggled) this.envelopeBox.querySelector(`.tree-row[data-path="${CSS.escape(toggled)}"] .tree-toggle`)?.focus({ preventScroll: true })
  }

  // Opens the rows above a field and marks it, for a pill the pointer rests on.
  link(pattern) {
    if (this.view !== "tree" || !this.envelopeBox) return
    const input = this.editor.selectedEvent()
    const concrete = pattern.split(".").map((key) => (key === "*" ? "0" : key))
    let grew = false
    for (let k = 1; k < concrete.length; k++) {
      const path = concrete.slice(0, k).join(".")
      const value = globalThis.PostieCore.read(input, path)
      if (!this.expanded.has(path) && value && typeof value === "object") { this.expanded.add(path); grew = true }
    }
    if (grew) this.paintEnvelope()
    for (let k = concrete.length; k > 0; k--) {
      const row = this.envelopeBox.querySelector(`.tree-row[data-path="${CSS.escape(concrete.slice(0, k).join("."))}"]`)
      if (row) {
        row.classList.add("is-linked")
        row.scrollIntoView({ block: "nearest" })
        break
      }
    }
  }

  markRow(path) {
    const row = this.envelopeBox && this.envelopeBox.querySelector(`.tree-row[data-path="${CSS.escape(path)}"]`)
    if (row) row.classList.add("is-linked")
  }

  // Opens the rows down to the first item of a list, for a new "For each".
  expandTo(path) {
    const keys = path.split(".").map((key) => (key === "*" ? "0" : key))
    for (let k = 1; k <= keys.length + 1; k++) this.expanded.add(keys.concat("0").slice(0, k).join("."))
    this.paintEnvelope()
  }
}

function preview(value) {
  const kind = kindOf(value)
  if (kind === "list") return `[${value.length} item${value.length === 1 ? "" : "s"}]`
  if (kind === "object") return `{${Object.keys(value).length}}`
  if (kind === "text") return JSON.stringify(value.length > 60 ? value.slice(0, 60) + "…" : value)
  return String(value)
}

// The time of an event in the viewer's zone, with the date unless it is today, and with its year unless it is this one.
function shortTime(at) {
  const time = at.toLocaleTimeString("en-US", { hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
  const today = new Date()
  if (today.toDateString() === at.toDateString()) return time
  return `${at.toLocaleDateString("en-US", { month: "short", day: "numeric", year: today.getFullYear() === at.getFullYear() ? undefined : "numeric" })} ${time}`
}

// What the name of an event says besides its kind.
function apart(name, topic) {
  return name && topic && name.startsWith(topic) ? name.slice(topic.length).replace(/^ · /, "") : name
}

// A mark for each of these results that differs from the others, or a dot while there is none.
function marksOf(results) {
  const marks = Object.keys(MARKS).filter((status) => results.includes(status)).map((status) => mark(...MARKS[status]))
  return marks.length ? marks : [ h("span", { class: "note editor-dot" }, h("span", { class: "flow-dot", role: "img", "aria-label": "Not run yet" })) ]
}
