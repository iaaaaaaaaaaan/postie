import { Controller } from "@hotwired/stimulus"

// Takes the focus as soon as the page shows it, as autofocus does. For autofocus, Safari draws a ring after a click too.
// As Turbo does with autofocus, a preview from its cache stays as it is, or the page would open where the focus is.
export default class extends Controller {
  connect() {
    if (!document.documentElement.hasAttribute("data-turbo-preview")) this.element.focus()
  }
}
