import { Controller } from "@hotwired/stimulus"

const FIELDS = "input, select, textarea, [contenteditable=true]"

// The field in which a person works stays as it is while an answer draws the page around it, also while they are in a
// menu about it. What they opened stays open, and an answer can open more.
export default class extends Controller {
  hold({ target }) {
    if (target.closest("[popover]")) return

    this.letGo()
    this.field = target.closest(FIELDS)
    this.field?.toggleAttribute("data-turbo-permanent", true)
  }

  release({ target, relatedTarget }) {
    if (relatedTarget) keepFocusFrom(target)
    if (!relatedTarget?.closest("[popover]")) this.letGo()
  }

  letGo() {
    this.field?.toggleAttribute("data-turbo-permanent", false)
    this.field = null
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
