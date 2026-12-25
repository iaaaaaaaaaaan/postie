import { Controller } from "@hotwired/stimulus"

// A preview of what a person filled in. It goes when they change that, and with it the button that saves. A hint says
// how to get that button back.
export default class extends Controller {
  static targets = [ "result", "hint", "secrets" ]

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

  // The fields of the secrets are outside the preview, so that what a person pasted stays. Only the server knows whether the
  // saved secret still goes to this URL.
  secretsTargetConnected({ dataset }) {
    for (const [ id, placeholder ] of Object.entries(JSON.parse(dataset.placeholders))) document.getElementById(id).placeholder = placeholder
  }

  hideResults() {
    this.resultTargets.forEach((result) => result.remove())
    this.hintTarget.hidden = false
  }
}
