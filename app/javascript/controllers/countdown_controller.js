import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { swallowPressesOnWhatComes } from "second_press"
import { underWay } from "under_way"

const ASK_EVERY = 1000
const ASK_LATE_EVERY = 5000 // once postie is late for a while, as when its worker is down
const LATE_AFTER = 10000 // the time is up, and postie does the deletion within seconds
const READ_AGAIN_AFTER = 5000
const asking = new Map() // by deletion, so its countdowns on one page ask once
let refreshed = -Infinity // by any countdown of the page, since one new page is for all of them

// Counts down to a deletion, and says what postie says of it. A page knows only what was true when it was drawn, and Back
// shows it again as it was, so the countdown asks at once and then each second, and every 5 seconds once postie is more
// than 10 seconds late. When the deletion is over, done or taken back by anyone, it reads the page again, or only the
// frame around it, so it leaves alone what a person types there, and gives back a Delete that waited for it. When its
// page is gone, it goes where that page leads.
export default class extends Controller {
  static values = { seconds: Number, url: String, endsAt: Number }

  connect() {
    this.refreshed = -Infinity
    this.askAt = 0
    this.frame = this.element.closest("turbo-frame")
    this.frame?.addEventListener("turbo:frame-missing", this.leave)
    this.tick()
    this.clock = setInterval(() => this.tick(), ASK_EVERY)
  }

  disconnect() {
    this.frame?.removeEventListener("turbo:frame-missing", this.leave)
    clearInterval(this.clock)
  }

  // The end is kept on the element, so a page that Back brings again counts on from it, until postie answers. A morph
  // takes it off, and then the seconds are new.
  endsAtValueChanged() {
    if (!this.endsAtValue) this.endsAtValue = Date.now() + this.secondsValue * 1000
  }

  tick() {
    this.show()
    if (Date.now() >= this.askAt) this.ask()
  }

  show() {
    const left = Math.ceil((this.endsAtValue - Date.now()) / 1000)
    this.element.textContent = left > 0 ? `in ${left} s` : "any moment now"
  }

  async ask() {
    const seconds = await answer(this.urlValue)
    if (!this.element.isConnected) return

    if (seconds === null) {
      this.giveBack()
      this.readAgain()
    } else if (seconds === undefined) {
      if (Date.now() >= this.endsAtValue) this.readAgain()
    } else {
      this.endsAtValue = Date.now() + seconds * 1000
      if (seconds > 0) this.lateSince = undefined
      else this.lateSince ??= Date.now()
      this.askAt = this.lateSince && Date.now() - this.lateSince > LATE_AFTER ? Date.now() + ASK_LATE_EVERY : 0
      this.show()
    }
  }

  giveBack() {
    for (const button of document.querySelectorAll(`[data-countdown-held="${CSS.escape(this.urlValue)}"]`)) {
      button.disabled = false
      button.removeAttribute("title")
      button.removeAttribute("data-countdown-held")
    }
  }

  // When the deletion is over, or when postie does not answer after its time, such as for a person who is signed out.
  // Until the page or the frame is new, the countdown goes on asking, and reads it again after a while.
  readAgain() {
    const now = performance.now()
    if (now - this.refreshed < READ_AGAIN_AFTER || (!this.frame && underWay())) return

    swallowPressesOnWhatComes()
    if (this.frame) {
      this.refreshed = now
      if (this.frame.src) this.frame.reload()
      else this.frame.src = location.href
    } else if (now - refreshed >= ASK_EVERY) {
      this.refreshed = refreshed = now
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
