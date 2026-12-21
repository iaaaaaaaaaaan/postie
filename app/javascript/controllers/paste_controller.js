import { Controller } from "@hotwired/stimulus"

// A JSON body or a curl command that a person pastes anywhere on the page, outside a field, goes into the field and is
// sent. What is too large for postie to read stays here, and the field says so.
export default class extends Controller {
  static targets = [ "field", "tooLarge" ]
  static values = { largest: Number }

  // After a refusal, the keyboard is where the reason is.
  connect() {
    if (this.fieldTarget.getAttribute("aria-invalid") === "true") this.fieldTarget.focus()
  }

  take(event) {
    const { target, clipboardData } = event
    if (target.isContentEditable || target.closest?.("input, textarea, select")) return

    const text = clipboardData?.getData("text/plain") ?? ""
    if (!text.trim()) return

    event.preventDefault()
    this.fieldTarget.value = text
    this.element.requestSubmit()
  }

  // The wire reads itself again while a person writes here, or reads the reason for a refusal. Both stay, as long as the
  // form sends to the same source.
  keep(event) {
    const { target, detail: { newElement } } = event
    if (target === this.element && newElement?.action === this.element.action) event.preventDefault()
  }

  check(event) {
    if (new TextEncoder().encode(this.fieldTarget.value.trim()).length <= this.largestValue) return

    event.preventDefault()
    const error = this.tooLargeTarget.content.firstElementChild.cloneNode(true)
    this.element.querySelector(`#${error.id}`)?.remove()
    this.fieldTarget.closest(".field").append(error)
    this.fieldTarget.setAttribute("aria-invalid", "true")
    const described = new Set([ error.id, ...(this.fieldTarget.getAttribute("aria-describedby") ?? "").split(" ").filter(Boolean) ])
    this.fieldTarget.setAttribute("aria-describedby", [ ...described ].join(" "))
    this.fieldTarget.focus()
  }
}
