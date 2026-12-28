import { Controller } from "@hotwired/stimulus"
import { swallowPressesHere } from "second_press"

const PAUSE = 150 // milliseconds without a key
const PATIENCE = 5000
const AGAIN = 3000
const TOO_LONG = 413

// Sends a form a moment after a person stops typing in it. The requests of the form go one after the other, also those
// of its buttons, so that what a person wrote first never comes last.
export default class extends Controller {
  static targets = [ "form", "silence", "tooLong", "refusal", "answer" ]

  // A person can be quicker than the scripts of the page.
  connect() {
    this.waiting = []
    if ([ ...this.formTarget.elements ].some(isChanged)) this.later({})
  }

  disconnect() {
    clearTimeout(this.timer)
    clearTimeout(this.patience)
  }

  // A field in a menu, such as one for a search, belongs to no form.
  later({ target }) {
    if (target?.form === null) return

    this.changed = true
    this.sendIn(PAUSE)
  }

  now() {
    if (this.changed) this.sendIn(0)
  }

  // A form that went out after this would cancel the visit, and the visit cancels the one that is on its way, also after
  // Enter in a field, which has a button too. A page that only reads itself again does not leave.
  leave({ detail }) {
    if (detail?.action === "replace" && detail.url === location.href) return

    clearTimeout(this.timer)
    const isOnItsWay = this.submission && !this.submission.submitter?.hasAttribute("formaction")
    if (this.changed || isOnItsWay) navigator.sendBeacon(this.formTarget.action, new FormData(this.formTarget))
    this.changed = false
  }

  takeTurn(event) {
    if (!this.submission) return

    event.preventDefault()
    this.waiting = [ ...this.waiting, event.submitter ]
  }

  start({ target, detail: { formSubmission } }) {
    if (target !== this.formTarget) return

    const { submitter } = formSubmission
    if (submitter && !submitter.closest("[popover]")) swallowPressesHere()
    clearTimeout(this.timer)
    this.changed = false
    this.submission = formSubmission
    if (!submitter?.hasAttribute("data-patient")) this.patience = setTimeout(() => this.giveUp(), PATIENCE)
  }

  // An error page in the place of an answer would take away what the person wrote.
  receive(event) {
    const { fetchResponse } = event.detail

    if (event.target === this.formTarget && fetchResponse.failed && !isStream(fetchResponse)) event.preventDefault()
  }

  // A visit of the person cancels a request, and nothing is left to do then.
  end({ detail: { formSubmission, fetchResponse, success } }) {
    if (formSubmission !== this.submission || isStream(fetchResponse)) return

    const wasCancelled = success === undefined
    const isRefused = fetchResponse && !fetchResponse.serverError
    if (!wasCancelled && !isRefused) return this.giveUp()

    this.showRefusal(wasCancelled || success ? null : fetchResponse.statusCode)
    this.letNextGo()
  }

  // The last part of an answer that postie draws. Turbo draws one only after it told that the request is over.
  answerTargetConnected() {
    this.silenceTarget.hidden = true
    this.showRefusal(null)
    this.letNextGo()
    if (this.waiting?.length > 0) this.sendNext()
  }

  showRefusal(status) {
    this.tooLongTarget.hidden = status !== TOO_LONG
    this.refusalTarget.hidden = status === null || status === TOO_LONG
  }

  // The form tries again until postie answers, whatever it was that got no answer.
  giveUp() {
    this.letNextGo()
    this.silenceTarget.hidden = false
    this.tryAgain()
  }

  letNextGo() {
    clearTimeout(this.patience)
    this.submission = null
  }

  tryAgain() {
    this.waiting = []
    this.changed = true
    this.sendIn(AGAIN)
  }

  // Each press does something, and one request without a press has all that a person typed.
  sendNext() {
    const buttons = this.waiting.filter((button) => button?.isConnected)
    this.waiting = buttons.slice(1)
    this.formTarget.requestSubmit(buttons[0])
  }

  sendIn(pause) {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.formTarget.requestSubmit(), pause)
  }
}

function isStream(fetchResponse) {
  return fetchResponse?.contentType?.startsWith("text/vnd.turbo-stream.html")
}

function isChanged(field) {
  if (field.localName === "select") return !field.selectedOptions[0]?.defaultSelected

  return field.matches("input:not([type=radio]), textarea") && field.value !== field.defaultValue
}
