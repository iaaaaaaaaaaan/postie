import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

const ASK_EVERY = 2
let asked = -Infinity // by any countdown of the page, since one answer is for all of them

// Counts down to what postie does next. Then it asks for the page again, or for the frame around it, until postie has done
// it or somebody took it back. A frame asks for itself only. When its page is gone, it goes where that page leads.
export default class extends Controller {
  static values = { seconds: Number }

  connect() {
    this.frame = this.element.closest("turbo-frame")
    this.frame?.addEventListener("turbo:frame-missing", this.leave)
    this.clock = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    this.frame?.removeEventListener("turbo:frame-missing", this.leave)
    clearInterval(this.clock)
  }

  secondsValueChanged() {
    this.end = performance.now() + this.secondsValue * 1000
  }

  tick() {
    const now = performance.now()
    const left = Math.ceil((this.end - now) / 1000)

    this.element.textContent = left > 0 ? `in ${left} s` : "any moment now"
    if (left < 0 && now - asked >= ASK_EVERY * 1000) {
      asked = now
      this.ask()
    }
  }

  ask() {
    if (!this.frame) Turbo.visit(location.href, { action: "replace" })
    else if (this.frame.src) this.frame.reload()
    else this.frame.src = location.href
  }

  leave(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }
}
