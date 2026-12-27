import { Controller } from "@hotwired/stimulus"

const FIELD = "application/x-postie-field"

// Takes a field that a person drops, and presses its button with it.
export default class extends Controller {
  static targets = [ "button" ]

  over(event) {
    if (!event.dataTransfer.types.includes(FIELD) || event.target.closest("[contenteditable]")) return

    event.preventDefault()
    this.element.classList.add("is-drop-target")
  }

  leave() {
    this.element.classList.remove("is-drop-target")
  }

  drop(event) {
    if (!event.dataTransfer.types.includes(FIELD) || event.target.closest("[contenteditable]")) return

    event.preventDefault()
    this.leave()
    const url = new URL(this.buttonTarget.formAction)
    url.searchParams.set("path", event.dataTransfer.getData(FIELD))
    this.buttonTarget.formAction = url.href
    this.buttonTarget.click()
  }
}
