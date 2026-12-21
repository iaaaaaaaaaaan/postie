import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

const ASK_EVERY = 1000
const asking = new Map() // by deletion, so its countdowns on one page ask once
let refreshed = -Infinity // by any countdown of the page, since one new page is for all of them

// Counts down to a deletion, and says what postie says of it. A page knows only what was true when it was drawn, and Back
// shows it again as it was, so the countdown asks at once and then each second. When the deletion is over, done or taken
// back by anyone, it reads the page again, or only the frame around it, so it leaves alone what a person types there, and
// gives back a Delete that waited for it. When its page is gone, it goes where that page leads.
export default class extends Controller {
  static values = { seconds: Number, url: String, endsAt: Number }

  connect() {
    if (!this.endsAtValue) this.endsAtValue = Date.now() + this.secondsValue * 1000
    this.frame = this.element.closest("turbo-frame")
    this.frame?.addEventListener("turbo:frame-missing", this.leave)
    this.tick()
    this.clock = setInterval(() => this.tick(), ASK_EVERY)
  }

  disconnect() {
    this.frame?.removeEventListener("turbo:frame-missing", this.leave)
    clearInterval(this.clock)
  }

  tick() {
    this.show()
    if (!document.hidden) this.ask()
  }

  show() {
    const left = Math.ceil((this.endsAtValue - Date.now()) / 1000)
    this.element.textContent = left > 0 ? `in ${left} s` : "any moment now"
  }

  async ask() {
    const seconds = await answer(this.urlValue)
    if (seconds === undefined || !this.element.isConnected || this.over) return

    if (seconds === null) {
      this.end()
    } else {
      this.endsAtValue = Date.now() + seconds * 1000
      this.show()
    }
  }

  end() {
    this.over = true
    clearInterval(this.clock)
    for (const button of document.querySelectorAll(`[data-countdown-held="${CSS.escape(this.urlValue)}"]`)) {
      button.disabled = false
      button.removeAttribute("title")
      button.removeAttribute("data-countdown-held")
    }
    this.refresh()
  }

  refresh() {
    if (this.frame) {
      if (this.frame.src) this.frame.reload()
      else this.frame.src = location.href
    } else if (performance.now() - refreshed > ASK_EVERY) {
      refreshed = performance.now()
      Turbo.visit(location.href, { action: "replace" })
    }
  }

  leave(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }
}

// The seconds that the deletion has left, null once it is over, or undefined when postie did not say.
function answer(url) {
  if (!asking.has(url)) {
    const request = fetch(url, { headers: { Accept: "application/json" }, cache: "no-store" })
      .then((response) => (response.ok ? response.json() : {}))
      .then((json) => ("seconds" in json ? json.seconds : undefined))
      .catch(() => undefined)
      .finally(() => asking.delete(url))
    asking.set(url, request)
  }
  return asking.get(url)
}
