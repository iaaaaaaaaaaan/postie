import { Controller } from "@hotwired/stimulus"

// A preview of what a person filled in. It goes when they change that, and with it the button that saves. A hint says
// how to get that button back.
export default class extends Controller {
  static targets = [ "result", "hint" ]

  start() {
    this.changed = false
  }

  clear() {
    this.changed = true
    this.hideResults()
  }

  // It can arrive after a change.
  resultTargetConnected() {
    if (this.changed) this.hideResults()
  }

  hideResults() {
    this.resultTargets.forEach((result) => result.remove())
    this.hintTarget.hidden = false
  }
}
