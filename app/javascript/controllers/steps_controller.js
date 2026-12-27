import { Controller } from "@hotwired/stimulus"

// Shows each new step from its top, unless the person reads or types further down.
export default class extends Controller {
  static values = { done: Number }

  doneValueChanged(done, before) {
    const isNew = before !== undefined
    const isInView = this.element.parentElement.getBoundingClientRect().bottom > 0
    const isTyping = document.activeElement.matches("input, select, textarea")

    if (isNew && isInView && !isTyping) scrollTo(0, 0)
  }
}
