import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  toggle() {
    const expanded = this.element.getAttribute("aria-expanded") === "true"
    this.element.setAttribute("aria-expanded", !expanded)
  }

  collapse() {
    this.element.setAttribute("aria-expanded", false)
  }
}
