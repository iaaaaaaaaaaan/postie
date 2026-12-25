import { Controller } from "@hotwired/stimulus"
import { swallowSecondPress } from "second_press"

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
    swallowSecondPress()
  }

  closeFromOutside({ target }) {
    if (!this.element.contains(target)) this.close()
  }

  closeOnFocusOut({ relatedTarget }) {
    if (relatedTarget && !this.element.contains(relatedTarget)) this.close()
  }
}
