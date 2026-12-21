import { Controller } from "@hotwired/stimulus"

// Submits the form of its button as soon as the page shows it.
export default class extends Controller {
  connect() {
    this.element.form.requestSubmit(this.element)
  }
}
