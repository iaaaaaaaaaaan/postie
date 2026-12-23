import { Controller } from "@hotwired/stimulus"

const DOUBLE_CLICK = 500

// The second press of a double click falls on what was under the menu, or on the next page. Nobody meant that.
function swallowSecondPress(event) {
  if (event.detail < 2) return

  event.preventDefault()
  event.stopPropagation()
}

export default class extends Controller {
  static targets = [ "summary" ]

  close() {
    this.element.open = false
  }

  closeAndRestoreFocus() {
    if (!this.element.open) return

    this.close()
    this.summaryTarget.focus()
  }

  pick() {
    this.closeAndRestoreFocus()

    addEventListener("click", swallowSecondPress, true)
    setTimeout(() => removeEventListener("click", swallowSecondPress, true), DOUBLE_CLICK)
  }

  closeFromOutside({ target }) {
    if (!this.element.contains(target)) this.close()
  }

  closeOnFocusOut({ relatedTarget }) {
    if (relatedTarget && !this.element.contains(relatedTarget)) this.close()
  }
}
