import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

const SHORTEST = 1000
const LONGEST = 30_000
const MINUTE = 60_000
const RESTING = 30_000

// Keeps an open page true: on each signal, and every minute for the times on it, it asks for the same page again and
// Turbo morphs it. Turbo's own refresh waits until the signals pause, which on a busy postie they never do, and drops
// one that comes during another visit.
export default class extends Controller {
  static targets = [ "stream", "row", "line", "older", "landing", "own" ]

  initialize() {
    this.touched = new WeakSet()
  }

  // Moving the element connects this again, with what it knew before. A timer that was cleared then would stop it for good.
  connect() {
    this.timer = this.started = null
    this.leaving = false
    this.pause = SHORTEST
    this.top = 0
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
    if (this.leaving || this.started || document.querySelector("dialog[open]")) return this.ask()

    // As with a refresh of Turbo's own, the page as it was is no snapshot to keep: what is open on it stays open. Only this
    // visit morphs the page. Any other answer, such as one to a form that failed, replaces it, so it shows all.
    this.started = performance.now()
    this.refreshing = true
    Turbo.visit(window.location.href, { action: "replace", shouldCacheSnapshot: false, refresh: { method: "morph", scroll: "preserve" } })
    this.refreshing = false
  }

  // A visit of the person comes first, and cancels one of this page. Nobody waits for one of this page, so it takes back
  // what Turbo says for each visit, that the page is busy. A screen reader can skip a busy page.
  leave(event) {
    if (event.type === "turbo:submit-start") this.press(event)
    this.leaving = !this.refreshing
    this.extending = this.hasOlderTarget && event.detail.url === this.olderTarget.href

    if (this.leaving) {
      this.started = null
    } else {
      document.documentElement.removeAttribute("aria-busy")
    }
  }

  // A form is on its way before Turbo says so with a visit. Only an answer that is a page leads on: to a visit, or to a
  // refusal that Turbo shows once all of it is here, and as a morph that keeps the refusal out of the editor if this page
  // asked for itself meanwhile. That page connects this again. After a stream, which is read at once, no answer, or one
  // for a frame alone, the person is still here.
  stay({ target, detail: { fetchResponse } }) {
    const page = fetchResponse?.isHTML && !fetchResponse.contentType.startsWith("text/vnd.turbo-stream.html")
    if (!page || target.closest("turbo-frame:not([target=_top])")) this.leaving = false
  }

  // Turbo forgets the place of a page with each visit, also with one of this page, and saves it only when the page
  // scrolls. Without this, Back leads to the top.
  // A page that takes long to make is asked for less often.
  arrive() {
    this.leaving = false
    dispatchEvent(new Event("scroll"))
    if (!this.started) return

    this.pause = Math.min(Math.max(5 * (performance.now() - this.started), SHORTEST), LONGEST)
    this.started = null
  }

  // While postie restarts, the page stays as it is and asks again later. So does one on which a person works, when what it
  // is about is gone, and its address leads elsewhere, such as to the change log.
  receive(event) {
    const { serverError, failed, redirected } = event.detail.fetchResponse
    if (this.started && event.target === document.documentElement && (serverError || ((failed || redirected) && this.hasOwnTarget))) this.wait(event)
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

  // A page with a line that a person holds still has to end with its last one, and it says what became of the row that they are
  // in or press in. The address never says so, because postie leads back to it after a sign-in.
  reach({ target, detail: { fetchOptions: { headers } } }) {
    if (this.refreshing && this.hasLineTarget && this.heldLine()) headers["X-Wire-Last"] = this.lineTargets.at(-1).id.match(/\d+$/)[0]

    const row = this.refreshing ? this.ownRow : target.matches("form") && this.rowOf(target)
    if (row) headers["X-Wire-Row"] = new URLSearchParams({ id: row.id, name: row.dataset.name, at: this.rowTargets.indexOf(row) }).toString()
  }

  // Keeps the line of a person where it is, whatever comes in or changes above it. Browsers can do that for the first
  // line on the screen, but not when Turbo morphs this page, and never at the top of one. So does what a person presses in
  // a row of what needs them: the page that comes can have news of the rows above it.
  hold({ detail }) {
    this.line = this.row = null
    if (!this.started && !this.extending && !(detail.renderMethod === "morph" && this.pointedAt(this.rowTargets))) return

    const { render } = detail

    detail.render = (page, newPage) => {
      // A question that a person opened while this page was on its way stays as they saw it, and the page asks again.
      if (this.started && document.querySelector("dialog[open]")) return this.ask()

      const { atTop } = this
      const row = this.row = this.ownRow
      const height = row?.getBoundingClientRect().height
      const line = this.line = this.heldLine(newPage)
      const before = line?.getBoundingClientRect().top
      const focused = document.activeElement

      render(page, newPage)

      if (!focused?.isConnected) this.land()
      this.prop(row, height)

      if (line?.isConnected) {
        this.scroll(line.getBoundingClientRect().top - before)
      } else if (atTop && scrollY > 0 && !this.pointing) {
        scrollTo(0, 0)
      }
      this.top = atTop ? scrollY : 0
    }
  }

  // The next step of a first run shows from its top, also to a person who was further down in the step before. One who reads
  // the wire below, or types there, stays. The title is no sign of a step: it changes with each webhook in the last one.
  follow({ detail }) {
    if (!this.hasLandingTarget) return

    const { render } = detail
    const { step } = this
    const inView = this.landingTarget.parentElement.getBoundingClientRect().bottom > 0

    detail.render = (page, newPage) => {
      render(page, newPage)

      const moved = this.hasLandingTarget && this.step !== step
      const busy = this.started && (this.line || document.activeElement.matches("input, select"))
      if (moved && inView && !busy) scrollTo(0, 0)
    }
  }

  get step() {
    return this.element.querySelector("[aria-current=step]")?.textContent
  }

  // The keyboard goes on with the page when what it was on is gone, to the step that the page is at now.
  land() {
    if (this.hasLandingTarget) this.landingTarget.focus({ preventScroll: true })
  }

  // Scrolls also where the page is too short for it.
  scroll(distance) {
    if (!distance) return

    const { style } = this.element

    style.minBlockSize = `${innerHeight + distance - this.element.getBoundingClientRect().top}px`
    style.marginBlockStart = `${Math.max(0, -distance - scrollY)}px`
    scrollBy(0, distance)
  }

  // Also where postie scrolled from there to hold a line. A person who scrolls on from that place reads.
  get atTop() {
    return scrollY <= 0 || scrollY === this.top
  }

  // The line that a person points at, has focused or reads, or the row of what needs them. A person at the top of the page
  // reads what comes in.
  heldLine(newPage = document) {
    const lines = [ ...this.rowTargets, ...this.lineTargets ].filter((line) => {
      const { top, bottom } = line.getBoundingClientRect()
      return bottom > 0 && top < innerHeight
    })
    const chosen = this.pointedAt(lines)
    if (chosen && this.pointing) return chosen
    if (this.atTop) return null

    const staying = lines.filter((line) => newPage.querySelector(`#${line.id}`))
    return staying.find((line) => line === chosen) ?? staying.find((line) => line.getBoundingClientRect().top >= 0) ?? staying[0]
  }

  // The row that a person is in keeps its height, however little is left to say in it, or the button of the next one would come
  // under their pointer. It lets go once they are elsewhere. One that they pressed in has its height from there, see steady.
  prop(row, height) {
    if (this.propped && this.propped !== row) {
      this.propped.style.minBlockSize = ""
      this.propped = null
    }
    if (row?.isConnected && !row.style.minBlockSize) {
      row.style.minBlockSize = `${height}px`
      this.propped = row
    }
  }

  // Safari gives no focus to a button that is pressed, so only this tells that a person with a finger is in the row. What is
  // open in it stays open, or the rows below would come up while the person goes on to one of them.
  press({ target }) {
    this.pressed = this.rowOf(target)
    if (!this.pressed) return

    this.point()
    for (const details of this.pressed.querySelectorAll("details[open]")) this.touched.add(details)
  }

  // Where a person points, also one who rests there, or what they press.
  get ownRow() {
    const row = this.pointedAt(this.rowTargets)
    return row?.querySelector("dialog[open]") ? null : row
  }

  // Who presses in a dialog of a row is in the middle of the screen and not in the row.
  rowOf(element) {
    return element.closest("dialog") ? null : this.rowTargets.find((row) => row.contains(element))
  }

  // A finger points at nothing any more once the button that it pressed is gone.
  pointedAt(lines) {
    return lines.find((line) => line.matches(":hover")) ?? lines.find((line) => line.contains(document.activeElement)) ??
      lines.find((line) => line === this.pressed && this.pointing)
  }

  // With the mouse or the keyboard. After a while without either, a person only watches.
  point() {
    this.pointed = performance.now()
  }

  // In Safari, a mouse that rests also moves when the page scrolls under it.
  move({ screenX, screenY }) {
    if (screenX !== this.x || screenY !== this.y) this.point()
    this.x = screenX
    this.y = screenY
  }

  get pointing() {
    return performance.now() - this.pointed < RESTING
  }

  // What postie told this person, such as "Saved", stays until they leave, and holds its place above a row that they press in.
  keepNotice(event) {
    const { target, detail: { newElement } } = event
    if (target.matches("[data-turbo-temporary]") && (this.started || (this.line && !newElement))) event.preventDefault()
  }

  // What a person types, opens or points at is theirs, and so is all that they work on, but for the frames in it. Not what a row
  // said: the page that comes says what became of it.
  spareElement(event) {
    const { target: element, detail: { newElement } } = event
    const own = this.ownTargets.includes(element)
    const focused = element === document.activeElement && element.matches("input, select")
    const typed = this.started && changed(element)
    const held = this.started && !newElement && this.line !== this.row && element.contains(this.line)

    if (own || focused || typed || held) event.preventDefault()
    if (own && newElement) this.refreshFrames(element, newElement)
  }

  // By their ids, since a script can have moved them to another place than the one that they have in the page that comes.
  refreshFrames(element, newElement) {
    for (const newFrame of newElement.querySelectorAll("turbo-frame")) {
      const frame = element.querySelector(`#${newFrame.id}`)
      if (frame) Turbo.morphElements(frame, newFrame)
    }
  }

  // The stream says itself whether it is connected. The page that comes never says so. What it would close stays open for as
  // long as a person is there: they may read it, and what is below it would come up.
  spareAttribute(event) {
    const { target, detail: { attributeName, mutationType } } = event
    const closes = mutationType === "remove" && (this.pointing || this.row?.contains(target))
    const opened = attributeName === "open" && (closes || this.touched.has(target) || this.ownTargets.some((own) => own.contains(target)))
    const connected = attributeName === "connected" && target === this.streamTarget
    if (opened || connected) event.preventDefault()
  }

  touch(event) {
    const details = event.target.closest("summary")?.parentElement
    if (details) this.touched.add(details)
  }
}

// What a person typed or picked, and did not send yet.
function changed(element) {
  if (element.matches("select")) return element.selectedIndex !== Math.max([ ...element.options ].findIndex((option) => option.defaultSelected), 0)

  return element.matches("input") && element.value !== element.defaultValue
}
