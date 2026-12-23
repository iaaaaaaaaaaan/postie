import { Controller } from "@hotwired/stimulus"

// Takes the focus as soon as the page shows it, as autofocus does. For autofocus, Safari draws a ring after a click too.
export default class extends Controller {
  connect() {
    this.element.focus()
  }
}
