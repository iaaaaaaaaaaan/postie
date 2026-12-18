import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

const SHORTEST = 1000
const LONGEST = 30_000
const MINUTE = 60_000

// Keeps an open page true: on each signal, and every minute for the times on it, it asks for the same page again and
// Turbo morphs it. Turbo's own refresh waits until the signals pause, which on a busy postie they never do, and drops
// one that comes during another visit.
export default class extends Controller {
  static targets = [ "stream" ]

  connect() {
    this.pause = SHORTEST
    this.touched = new WeakSet()
    this.clock = setInterval(() => this.ask(), MINUTE)

    this.observer = new MutationObserver(() => this.catchUp())
    this.observer.observe(this.streamTarget, { attributeFilter: [ "connected" ] })
    this.catchUp()
  }

  disconnect() {
    this.observer.disconnect()
    clearInterval(this.clock)
    clearTimeout(this.timer)
  }

  // No stream repeats what it said before this page listened, at first or after a sleep.
  catchUp() {
    if (this.streamTarget.hasAttribute("connected")) this.ask()
  }

  hear(event) {
    if (event.target.getAttribute("action") !== "refresh") return

    event.preventDefault()
    this.ask()
  }

  look() {
    if (!document.hidden) this.ask()
  }

  ask() {
    this.timer ??= setTimeout(() => this.refresh(), this.pause)
  }

  refresh() {
    this.timer = null
    if (document.hidden) return
    if (this.leaving || this.started) return this.ask()

    this.started = performance.now()
    this.refreshing = true
    Turbo.visit(window.location.href, { action: "replace" })
    this.refreshing = false
  }

  // A visit of the person comes first, and cancels one of this page. Nobody waits for one of this page, so it takes back
  // what Turbo says for each visit, that the page is busy. A screen reader can skip a busy page.
  leave() {
    this.leaving = !this.refreshing

    if (this.leaving) {
      this.started = null
    } else {
      document.documentElement.removeAttribute("aria-busy")
    }
  }

  // A form is on its way before Turbo says so with a visit. When it does not arrive, the person is still here.
  stay(event) {
    if (event.detail.success === false) this.leaving = false
  }

  // A page that takes long to make is asked for less often.
  arrive() {
    this.leaving = false
    if (!this.started) return

    this.pause = Math.min(Math.max(5 * (performance.now() - this.started), SHORTEST), LONGEST)
    this.started = null
  }

  // While postie restarts, the page stays as it is and asks again later.
  receive(event) {
    if (this.started && event.target === document.documentElement && event.detail.fetchResponse.serverError) this.wait(event)
  }

  miss(event) {
    if (this.started && event.target === document.documentElement) this.wait(event)
  }

  wait(event) {
    event.preventDefault()
    this.started = null
    this.pause = 5 * SHORTEST
    this.ask()
  }

  // What a person types or opens is theirs.
  spareElement(event) {
    const field = event.target
    const typed = this.started && field.matches("input") && field.value !== field.defaultValue

    if (typed || (field === document.activeElement && field.matches("input, select"))) event.preventDefault()
  }

  spareAttribute(event) {
    if (event.detail.attributeName === "open" && this.touched.has(event.target)) event.preventDefault()
  }

  touch(event) {
    const details = event.target.closest("summary")?.parentElement
    if (details) this.touched.add(details)
  }
}
