// What a page refresh of Turbo leaves to us, on a page that changes while a person works on it.
import { Turbo } from "@hotwired/turbo-rails"
import { isWhereItPressed } from "second_press"

const THEIRS = "details, input:not([type=hidden]), textarea, option"
const KEPT = [ "open", "value", "checked", "selected" ]
const NOTICE = "[data-turbo-temporary]"
const BUTTON_OF_ROW = ".list-actions :is(a, button:enabled, summary):not(.copy *, dialog *)"
const LONGEST_HOLD = 10_000

let hasPressed = false
let heldSince = null
let answeredForm = null

// A page rests while nobody looks at it, and where Safari before version 27 would lose the line that somebody reads.
addEventListener("turbo:before-stream-render", (event) => {
  const refreshes = event.target.getAttribute("action") === "refresh"

  keepFocusFrom(document.activeElement)
  if (refreshes && isResting()) event.preventDefault()
})

document.addEventListener("visibilitychange", () => {
  const isLive = document.querySelector("turbo-cable-stream-source")

  if (isLive && !isResting()) Turbo.session.refresh(document.baseURI, { method: "morph", scroll: "preserve" })
})

// A refresh would cancel a form that is on its way. The answer to the form brings what is new.
addEventListener("turbo:before-visit", (event) => {
  const refreshes = event.detail.url === document.baseURI

  if (refreshes && document.querySelector("form[aria-busy]")) event.preventDefault()
})

// With its answer, a form is no longer on its way. In Safari, the answer can come to the page before Turbo says so.
addEventListener("turbo:before-fetch-response", ({ target }) => {
  if (target.matches("form")) target.removeAttribute("aria-busy")
})

// Turbo cancels a form when a person goes on, but not once its answer has begun to come in, and that would take them back.
// A version after 8.0.23 will do without this: https://github.com/hotwired/turbo/pull/1614
addEventListener("turbo:submit-end", ({ detail: { formSubmission, fetchResponse } }) => {
  if (fetchResponse?.redirected && formSubmission === Turbo.navigator.formSubmission) answeredForm = formSubmission
})
addEventListener("turbo:visit", cancelAnsweredForm)
addEventListener("turbo:submit-start", cancelAnsweredForm)

// Nobody waits for a refresh. A screen reader can skip a page that is busy.
addEventListener("turbo:visit", () => {
  if (isRefreshing()) document.documentElement.removeAttribute("aria-busy")
})

// While postie restarts, the page stays as it is, and so does one with an open question whose address leads elsewhere.
addEventListener("turbo:fetch-request-error", stayOnPage)
addEventListener("turbo:before-fetch-response", (event) => {
  const { serverError, redirected } = event.detail.fetchResponse

  if (serverError || (redirected && document.querySelector("dialog[open]"))) stayOnPage(event)
})

// No other button comes under a mouse that is on one of a row, for ten seconds at most. Whoever has pressed there waits
// to see what comes of it. LiveChannel tells the page again a little later.
addEventListener("click", () => hasPressed = true, true)
addEventListener("pointermove", (event) => {
  if (!isWhereItPressed(event)) hasPressed = false
}, { passive: true })
addEventListener("turbo:before-render", (event) => {
  if (isRefreshing() && isAboutToPress() && !isHeldTooLong()) {
    heldSince ??= performance.now()
    event.detail.render = () => {}
  } else {
    heldSince = null
  }
})

// The answer to a press can bring another button there, so the second press of a double click sends nothing.
addEventListener("click", (event) => {
  if (event.detail > 1 && event.target.closest("[type=submit]")) event.preventDefault()
}, true)

// What a person opened, typed or picked stays.
addEventListener("turbo:before-morph-attribute", (event) => {
  const { target, detail } = event
  const isTheirs = target.matches(THEIRS) && KEPT.includes(detail.attributeName)
  const isInUse = target.matches("details") || target === document.activeElement

  if (isTheirs && (isRefreshing() || isInUse)) event.preventDefault()
})

// So does a question that they opened, word for word, and a notice until the next one comes.
addEventListener("turbo:before-morph-element", (event) => {
  const { target, detail } = event
  const isGone = !detail.newElement
  const isQuestion = target.matches("dialog[open]") || (isGone && target.querySelector("dialog[open]"))
  const hasNextNotice = document.querySelectorAll(NOTICE).length > 1
  const isNotice = isGone && target.matches(NOTICE) && !hasNextNotice

  if (isNotice || (isQuestion && isRefreshing())) event.preventDefault()
})

// Turbo forgets where a page was when it refreshes, until the page scrolls again, and Back would lead to the top.
addEventListener("turbo:load", () => dispatchEvent(new Event("scroll")))

function isResting() {
  const isReading = document.querySelector(".wire > .lines")?.getBoundingClientRect().top < 0

  return document.hidden || (isReading && !CSS.supports("overflow-anchor", "auto"))
}

// With the next frame, Turbo gives the focus back to what had it when a stream came, although the person has gone on.
// In Safari, what an answer moves loses the focus too, but without this event, and gets it back.
function keepFocusFrom(element) {
  const refuse = () => element.focus = () => {}

  element.addEventListener("focusout", refuse)
  requestAnimationFrame(() => setTimeout(() => {
    element.removeEventListener("focusout", refuse)
    delete element.focus
  }))
}

function cancelAnsweredForm() {
  const hasGoneOn = Turbo.navigator.formSubmission !== answeredForm

  if (hasGoneOn && !isRefreshing()) answeredForm?.fetchRequest.cancel()
}

function isRefreshing() {
  return Boolean(Turbo.navigator.currentVisit?.refresh.method)
}

function isAboutToPress() {
  return !hasPressed && document.querySelector(`${BUTTON_OF_ROW}:hover`)
}

function isHeldTooLong() {
  return heldSince !== null && performance.now() - heldSince >= LONGEST_HOLD
}

function stayOnPage(event) {
  if (!isRefreshing() || event.target !== document.documentElement) return

  event.preventDefault()
  Turbo.navigator.currentVisit.fail()
}
