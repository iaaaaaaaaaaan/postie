import { Controller } from "@hotwired/stimulus"

const FIELDS = "input, select, textarea, [contenteditable=true]"

// An answer draws the page around the field in which a person works, also while they are in a menu about it, and around
// what they changed after the request went out, which the answer does not know. What they opened stays open, and an
// answer can open more.
export default class extends Controller {
  connect() {
    this.changed = new Set()
  }

  hold({ target }) {
    if (target.closest("[popover]")) return

    this.letGo()
    this.field = target.closest(FIELDS)
    this.mark(this.field)
  }

  release({ target, relatedTarget }) {
    keepFocusFrom(target)
    if (!relatedTarget?.closest("[popover]")) this.letGo()
  }

  letGo() {
    const { field } = this
    this.field = null
    this.mark(field)
  }

  change({ target }) {
    const field = target.closest(FIELDS) ?? target
    this.changed.add(field)
    this.mark(field)
  }

  // A request takes all along that changed so far.
  start({ target }) {
    if (target !== this.element) return

    const fields = [ ...this.changed ]
    this.changed.clear()
    fields.forEach((field) => this.mark(field))
  }

  mark(field) {
    field?.toggleAttribute("data-turbo-permanent", field === this.field || this.changed.has(field))
  }

  keepOpen(event) {
    const { attributeName, mutationType } = event.detail
    if (attributeName !== "open") return

    if (mutationType === "remove") event.preventDefault()
    else event.stopPropagation() // refresh.js lets nothing open.
  }
}

// With the next frame, Turbo gives the focus back to what had it when it began to draw, although the person has gone on.
function keepFocusFrom(element) {
  element.focus = () => {}
  requestAnimationFrame(() => delete element.focus)
}
