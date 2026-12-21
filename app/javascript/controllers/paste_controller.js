import { Controller } from "@hotwired/stimulus"

// A JSON body or a curl command that a person pastes anywhere on the page, outside a field, goes into the field and is
// sent. What is too large for postie to read stays here, and the field says so.
export default class extends Controller {
  static targets = [ "field", "tooLarge" ]
  static values = { largest: Number }

  // After a refusal, the keyboard is where the reason is.
  connect() {
    if (this.refused) this.select()
  }

  // A paste in a field stays there, unless it takes the place of all that postie refused.
  take(event) {
    const { target, clipboardData } = event
    const inField = target.isContentEditable || target.closest?.("input, textarea, select")
    if (inField && !(target === this.fieldTarget && this.refused && this.allSelected)) return

    event.preventDefault()
    if (this.held) return

    this.fieldTarget.value = clipboardData?.getData("text/plain") ?? ""
    this.element.requestSubmit()
  }

  // The wire reads itself again while a person writes here, or reads the reason for a refusal. Both stay, as long as the
  // form sends to the same source.
  keep(event) {
    const { target, detail: { newElement } } = event
    if (target === this.element && newElement?.action === this.element.action) event.preventDefault()
  }

  // While a paste is on its way, and after it became an event until the page moves on, a second one makes no second event.
  hold() {
    this.held = true
  }

  release({ detail: { success } }) {
    this.held = success
  }

  check(event) {
    if (this.held) return event.preventDefault()
    if (new TextEncoder().encode(this.fieldTarget.value.trim()).length <= this.largestValue) return

    event.preventDefault()
    const error = this.tooLargeTarget.content.firstElementChild.cloneNode(true)
    this.element.querySelector(`#${error.id}`)?.remove()
    this.fieldTarget.closest(".field").append(error)
    this.fieldTarget.setAttribute("aria-invalid", "true")
    const described = new Set([ error.id, ...(this.fieldTarget.getAttribute("aria-describedby") ?? "").split(" ").filter(Boolean) ])
    this.fieldTarget.setAttribute("aria-describedby", [ ...described ].join(" "))
    this.select()
  }

  // What was refused is selected, so that the next paste takes its place instead of going into it.
  select() {
    this.fieldTarget.focus()
    this.fieldTarget.select()
  }

  get refused() {
    return this.fieldTarget.getAttribute("aria-invalid") === "true"
  }

  get allSelected() {
    const { selectionStart, selectionEnd, value } = this.fieldTarget
    return selectionStart === 0 && selectionEnd === value.length
  }
}
