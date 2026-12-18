import { Controller } from "@hotwired/stimulus"

// A preview of what a person filled in. It goes when they change that, and with it the button that saves.
export default class extends Controller {
  static targets = [ "result" ]

  start() {
    this.changed = false
  }

  clear() {
    this.changed = true
    this.resultTargets.forEach((result) => result.remove())
  }

  // It can arrive after a change.
  resultTargetConnected(result) {
    if (this.changed) result.remove()
  }
}
