import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

const ASK_EVERY = 2

// Counts down to what postie does next. In a list it then asks for the page again, until postie has done it.
export default class extends Controller {
  static targets = [ "left" ]
  static values = { seconds: Number, reload: Boolean }

  connect() {
    this.clock = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    clearInterval(this.clock)
  }

  secondsValueChanged() {
    this.end = performance.now() + this.secondsValue * 1000
  }

  tick() {
    const left = Math.ceil((this.end - performance.now()) / 1000)

    this.leftTarget.textContent = left > 0 ? `in ${left} s` : "any moment now"
    if (this.reloadValue && left < 0 && left % ASK_EVERY === 0) Turbo.visit(location.href, { action: "replace" })
  }
}
