// The Input pane: the recent events of the source with the result of each, and the selected event.
import { h, icon, button } from "editor/dom"
import { kindOf, readableKey } from "editor/model"

const DOTS = {
  send: [ "check_circle", "Sends" ],
  skip: [ "minus_circle", "Skips" ],
  error: [ "x_circle", "Fails" ]
}
const NOT_RUN = [ "minus_circle", "Not run yet" ]
const ROOTS = [ "body", "headers", "event", "source" ]

export class InputPane {
  constructor(editor, element) {
    this.editor = editor
    this.element = element
    this.view = "tree"
    this.expanded = new Set([ "body", "headers" ])
    element.addEventListener("pointerover", (e) => {
      const row = e.target.closest(".tree-row")
      if (row) editor.linkFromTree(row.dataset.path)
    })
    element.addEventListener("pointerleave", () => editor.unlink())
  }

  // A render makes the buttons anew, so the one that had the keyboard goes by its text.
  render() {
    const pressed = this.element.querySelector(".editor-segmented")?.contains(document.activeElement) && document.activeElement.textContent
    const { state } = this.editor
    const count = state.events.length
    this.element.replaceChildren(
      h("header", { class: "editor-pane-header" },
        h("h2", { class: "editor-pane-title", text: "Input" }),
        h("span", { class: "editor-pane-note", text: state.loading ? state.sourceName : `${state.sourceName} · ${count} event${count === 1 ? "" : "s"}` })),
      state.loading ? h("p", { class: "editor-note", text: "Loading the recent events…" })
        : state.failed ? h("p", { class: "editor-note", text: "postie could not load the recent events. Reload the page to try again." })
        : count ? this.events() : this.empty())
    if (!state.loading && count) {
      this.envelopeBox = h("div", { class: "editor-scroll editor-envelope", tabindex: "0", role: "region", "aria-label": "Selected event" })
      this.element.append(
        h("div", { class: "editor-section-header" },
          h("h3", { class: "editor-section-title", text: "Selected event" }),
          h("div", { class: "editor-segmented", role: "group", "aria-label": "Show the event as" },
            [ [ "tree", "Tree" ], [ "json", "JSON" ] ].map(([ view, label ]) => button(label, { "aria-pressed": String(this.view === view), onclick: () => { this.view = view; this.render() } })))),
        this.envelopeBox)
      this.paintEnvelope()
      if (pressed) [ ...this.element.querySelectorAll(".editor-segmented button") ].find((button) => button.textContent === pressed)?.focus({ preventScroll: true })
    }
  }

  events() {
    const { state } = this.editor
    this.rows = state.events.map((input, i) => {
      const at = new Date(input.event.received_at)
      const dot = h("span", { class: "editor-dot" })
      const row = h("button", { type: "button", class: "editor-event", "aria-current": String(i === state.selected), onclick: () => this.editor.select(i) },
        dot,
        h("span", { class: "editor-event-name", text: this.editor.describe(input) }),
        h("span", { class: "editor-event-meta", title: at.toLocaleString("en-US", { dateStyle: "full", timeStyle: "long" }), text: `#${input.event.id} ${shortTime(at)}` }))
      return { row, dot }
    })
    this.paintResults()
    return h("div", { class: "editor-scroll editor-events", tabindex: "0", role: "region", "aria-label": "Recent events" },
      state.leftOut > 0 && h("p", { class: "editor-note", text: this.tooLarge() }),
      h("ul", null, this.rows.map(({ row }) => h("li", null, row))))
  }

  // The result dot of each event and the selected row, after a run or a pick.
  paintResults() {
    if (!this.rows) return
    const { state } = this.editor
    this.rows.forEach(({ row, dot }, i) => {
      const result = state.results[i]
      const [ name, label ] = result ? DOTS[result.status] : NOT_RUN
      dot.className = `editor-dot editor-dot-${result ? result.status : "skip"}`
      dot.replaceChildren(icon(name, label))
      row.setAttribute("aria-current", String(i === state.selected))
    })
  }

  tooLarge() {
    const { leftOut } = this.editor.state
    return `${leftOut} recent event${leftOut === 1 ? " was" : "s were"} too large to show. The editor loads up to 2 MB of events.`
  }

  empty() {
    const { state } = this.editor
    const hidden = state.leftOut > 0
    return h("div", { class: "editor-empty" },
      h("p", { class: "editor-empty-title", text: hidden ? "No events to show" : "No events yet" }),
      hidden && h("p", { text: this.tooLarge() }),
      h("p", { text: `${this.howToGetOne(hidden)} Its events will appear here, and the flow runs on each of them.` }),
      state.hookUrl && h("figure", { class: "code-block", "data-controller": "clipboard" },
        h("figcaption", { class: "code-block-header" }, "Webhook URL",
          h("span", { class: "code-block-copy" },
            h("span", { role: "status", "data-clipboard-target": "status" }),
            button("Copy", { "data-action": "clipboard#copy" }, icon("copy"), h("span", { text: "Copy" })))),
        h("pre", null, h("code", { "data-clipboard-target": "source", text: state.hookUrl }))))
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

// The time of an event in the viewer's zone, with the date unless it is today.
function shortTime(at) {
  const time = at.toLocaleTimeString("en-US", { hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
  const today = new Date().toDateString() === at.toDateString()
  return today ? time : `${at.toLocaleDateString("en-US", { month: "short", day: "numeric" })} ${time}`
}
