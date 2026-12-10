import { Controller } from "@hotwired/stimulus"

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

  closeFromOutside({ target }) {
    if (!this.element.contains(target)) this.close()
  }

  closeOnFocusOut({ relatedTarget }) {
    if (relatedTarget && !this.element.contains(relatedTarget)) this.close()
  }
}
