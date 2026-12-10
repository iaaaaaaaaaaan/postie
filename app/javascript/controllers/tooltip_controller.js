import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  dismiss() {
    this.element.toggleAttribute("data-dismissed", this.element.matches(":hover, :has(:focus-visible)"))
  }

  restore() {
    this.element.toggleAttribute("data-dismissed", false)
  }
}
