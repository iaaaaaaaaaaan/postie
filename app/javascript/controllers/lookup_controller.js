import { Controller } from "@hotwired/stimulus"

// Asks postie about what a person typed or picked, where a form cannot stand because it would be in another one.
export default class extends Controller {
  static targets = [ "field", "answer" ]
  static values = { url: String }

  ask() {
    const url = new URL(this.urlValue, location.href)
    url.searchParams.set(this.fieldTarget.name, this.fieldTarget.value)
    this.frame.src = url.href
  }

  get frame() {
    return this.hasAnswerTarget ? this.answerTarget : this.element.closest("turbo-frame")
  }
}
