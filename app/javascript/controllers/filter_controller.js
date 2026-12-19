import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  disconnect() {
    clearTimeout(this.timer)
  }

  type() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.submit(), 300)
  }

  submit() {
    clearTimeout(this.timer)
    this.element.requestSubmit()
  }
}
