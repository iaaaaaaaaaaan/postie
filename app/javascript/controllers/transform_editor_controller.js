import { Controller } from "@hotwired/stimulus"
import "transform/core"
import "transform/rich_text"
import "transform/edges"
import "transform/codegen"
import { h, button, useIcons } from "editor/dom"
import { NONCE, normalize, compact, sameFlow, convert } from "editor/model"
import { InputPane } from "editor/input"
import { FlowPane } from "editor/flow"
import { CodePane } from "editor/code"
import { OutputPane } from "editor/output"
import { ThreadSetting } from "editor/thread"
import { Popover } from "editor/menus"
import { ask } from "editor/server"

const { PostieCore: Core, PostieEdges: Edges, PostieCodegen: Codegen } = globalThis

const FIELD_TYPE = "application/x-postie-field"
const MAX_KB = 64
// The server says so too, but it reads no request that is far larger, and the page would have no answer.
const TOO_LARGE = `The transform is larger than ${MAX_KB} KB.`
const PAUSE = 300 // milliseconds without typing, before the server runs the code

// The editor of a connection: the recent events of its source (Input), the flow (Transform) and what
// the flow makes of the selected event (Output). The flow runs in the page on every change, with the
// same files the server runs, and the hidden field holds it for Save. The server runs a transform in
// JavaScript, since the page lets no text run as code, and makes the request that Output shows.
export default class extends Controller {
  static targets = [ "field", "source", "destination", "input", "flow", "output", "icons", "popover", "tab", "notice", "test" ]
  static values = { starter: Boolean, people: Array }

  connect() {
    useIcons(this.iconsTarget)
    this.people = this.peopleValue // read from the page once, since every pill asks for them
    this.useDestination()
    const { thread, ...stored } = JSON.parse(this.fieldTarget.value) || {}
    const code = stored.mode === "javascript" && typeof stored.code === "string" ? stored.code : null
    this.state = { mode: code === null ? "visual" : "javascript", code, thread: typeof thread === "string" ? thread : "", flow: normalize(this.storedFlow(stored), this.destination), events: [], results: [], selected: 0, loading: true, pills: "values" }
    if (code !== null) this.state.writtenFrom = compact(this.state.flow)
    this.starter = this.starterValue ? stored : null
    this.left = {} // by kind of destination, what the user made for it
    this.popover = new Popover(this.popoverTarget)
    this.thread = new ThreadSetting(this)
    this.inputPane = new InputPane(this, this.inputTarget)
    this.flowPane = new FlowPane(this, this.flowTarget)
    this.codePane = new CodePane(this, this.flowTarget)
    this.outputPane = new OutputPane(this, this.outputTarget)
    this.load()
  }

  disconnect() {
    this.request?.abort()
    this.question?.abort()
    clearTimeout(this.pause)
    this.flowPane.destroy()
    clearTimeout(this.noticeTimer)
  }

  // Markup of a destination gets a marker with the page's nonce. A marker never leaves the page, since
  // finalize turns it into markup or escapes it.
  useDestination() {
    this.kind = this.chosen.dataset.kind
    this.edge = Edges.edge(this.kind, NONCE, this.people)
    const destination = Edges.destinations[this.kind]
    this.destination = { ...destination, read: (markup) => destination.read?.(markup).map((piece) => this.named(piece)) }
  }

  // The edge for the values of one event, since whom a name means depends on where the event comes from.
  edgeFor(input) {
    return Edges.edge(this.kind, NONCE, this.people, input)
  }

  // A mention shows the person, since markup can hold only their id.
  named(piece) {
    const person = piece.t === "mention" && this.people.find((one) => one[this.destination.handle] === piece.id)
    return person ? { ...piece, text: `@${person.github || person.email.split("@")[0]}` } : piece
  }

  get chosen() { return this.destinationTarget.selectedOptions[0] }
  get isCode() { return this.state.mode === "javascript" }
  get pane() { return this.isCode ? this.codePane : this.flowPane }

  // A short message about something the editor did not do.
  notice(text) {
    this.noticeTarget.textContent = text
    clearTimeout(this.noticeTimer)
    this.noticeTimer = setTimeout(() => { this.noticeTarget.textContent = "" }, 6000)
  }

  // The flow in the field. One that the editor cannot show, from a request that did not come from it,
  // gives way to the starter.
  storedFlow(flow) {
    return Array.isArray(flow.steps) && !Core.validate(flow, this.edge) ? flow : Edges.starter(this.kind, Edges.sources.generic)
  }

  // ---------- events ----------

  async load() {
    this.request?.abort()
    const request = this.request = new AbortController()
    const option = this.sourceTarget.selectedOptions[0]
    Object.assign(this.state, { loading: true, failed: false, sourceName: option.textContent, events: [], leftOut: 0, results: [], ranWith: null, selected: 0 })
    this.render()
    try {
      const response = await fetch(option.dataset.eventsUrl, { headers: { accept: "application/json" }, signal: request.signal })
      if (!response.ok) throw new Error(response.statusText)
      const { hook_url: hookUrl, events, left_out: leftOut } = await response.json()
      Object.assign(this.state, { loading: false, hookUrl, events, leftOut })
    } catch (error) {
      if (request.signal.aborted) return
      Object.assign(this.state, { loading: false, failed: true })
    }
    this.offerStarter()
    this.render({ loaded: true })
  }

  // A new connection that still has its first flow gets the starter of the source its events come from.
  offerStarter() {
    if (this.isCode || !this.starter || !sameFlow(this.state.flow, this.starter)) return
    this.starter = Edges.starter(this.kind, this.sourceOf())
    this.state.flow = normalize(JSON.parse(JSON.stringify(this.starter)), this.destination)
    this.save()
  }

  selectedEvent() {
    return this.state.events[this.state.selected]
  }

  sourceOf() {
    return Edges.sourceOf(this.state.events[0] || { headers: {} })
  }

  describe(input) {
    return Edges.sourceOf(input).describe(input) || (this.state.hookUrl === null ? "New item" : "Webhook")
  }

  select(index) {
    this.state.selected = index
    this.inputPane.paintEnvelope()
    this.askAgain()
    this.paint()
  }

  // The selected event, and all of them when the code has not run on them yet.
  askAgain() {
    this.askServer(this.isCode && this.state.ranWith !== this.version() ? this.state.events : [ this.selectedEvent() ], 0)
  }

  // ---------- running ----------

  // Code says nothing about the events, so its box stays when they arrive, with the focus of whoever types in it.
  render({ loaded = false } = {}) {
    this.run()
    this.inputPane.render()
    if (loaded && this.isCode) this.pane.paint()
    else this.pane.render()
    this.thread.render()
    this.outputPane.render()
  }

  paint() {
    this.inputPane.paintResults()
    this.pane.paint()
    this.thread.render()
    this.outputPane.render()
  }

  // After every change of the flow: save it in the field, run it on every event, paint the results.
  changed({ rerender = false } = {}) {
    this.save()
    this.run()
    if (rerender) this.pane.render()
    else this.pane.paint()
    this.thread.render()
    this.inputPane.paintResults()
    this.outputPane.render()
  }

  run() {
    const { state } = this
    if (!this.isCode) state.results = state.events.map((input) => Edges.deliver(this.kind, { ...state.flow, ...this.threading }, input, NONCE, { people: this.people, preview: true }))
    this.askServer(this.isCode ? state.events : state.events.slice(state.selected, state.selected + 1))
    this.testTarget.disabled = !this.selectedEvent() || state.testing
  }

  // The value that keeps one thread, for a destination that has threads.
  get threading() {
    return this.state.thread && this.destination.threads?.by ? { thread: this.state.thread } : {}
  }

  save() {
    this.fieldTarget.value = JSON.stringify({ ...(this.isCode ? { mode: "javascript", code: this.state.code } : compact(this.state.flow)), ...this.threading })
    if (this.meter) this.meter.textContent = this.size()
  }

  // The results of these events on the server, for code, and the request of the selected one, for a
  // destination that shows it. An answer that comes after the next question is dropped.
  askServer(events, wait = PAUSE) {
    this.question?.abort()
    clearTimeout(this.pause)
    const { state } = this
    const selected = this.selectedEvent()
    Object.assign(state, { asking: Boolean(selected) && (this.isCode || this.destination.frame !== "chat"), unanswered: false })
    if (!state.asking) return
    const question = this.question = new AbortController()
    const version = this.version()
    this.pause = setTimeout(async () => {
      try {
        const { results } = this.tooLarge()
          ? { results: events.map(({ event }) => ({ id: event.id, logs: [], status: "error", message: TOO_LARGE })) }
          : await ask(this.chosen.dataset.previewUrl, { transform: this.fieldTarget.value, event_id: selected.event.id, event_ids: events.map(({ event }) => event.id) }, question.signal)
        if (events === state.events) state.ranWith = version
        for (const { request, ...result } of results) {
          if (request) state.request = { id: result.id, ...request }
          // Only the server knows a limit such as that of the headers, so it can refuse what a flow made.
          if (this.isCode || result.status === "error") state.results[state.events.findIndex(({ event }) => event.id === result.id)] = result
        }
      } catch (error) {
        if (question.signal.aborted) return
        state.unanswered = true
      }
      state.asking = false
      this.paint()
    }, wait)
  }

  // ---------- steps or code ----------

  // The flow becomes code once, and again only after the flow changed, so going back and forth loses nothing.
  useMode(mode) {
    const { state } = this
    if (mode === state.mode) return
    if (mode === "javascript" && !(state.writtenFrom && sameFlow(state.flow, state.writtenFrom))) {
      const fault = Core.validate(compact(state.flow), this.edge)
      if (fault) return this.notice(fault.message)
      this.write()
    }
    if (mode === "visual" && !state.converted) this.notice("Code does not turn back into steps, so these start over. Until you save, JavaScript still has your code.")
    Object.assign(state, { mode, results: [], ranWith: null })
    this.changed({ rerender: true })
    this.flowTarget.querySelector(`[data-mode="${mode}"]`).focus()
  }

  write() {
    const { state } = this
    state.writtenFrom = compact(state.flow)
    Object.assign(state, { code: Codegen.generate(state.writtenFrom, this.edge), converted: true })
  }

  // The header of the Transform pane, with what is particular to steps at its end.
  transformHeader(...tools) {
    this.meter = h("span", { class: "editor-pane-note", title: `A transform takes at most ${MAX_KB} KB`, text: this.size() })
    return h("header", { class: "editor-pane-header" },
      h("h2", { class: "editor-pane-title", text: "Transform" }),
      h("div", { class: "editor-segmented", role: "group", "aria-label": "Transform with" },
        [ [ "visual", "Visual" ], [ "javascript", "JavaScript" ] ].map(([ mode, label ]) => button(label, { "data-mode": mode, "aria-pressed": String(this.state.mode === mode), onclick: () => this.useMode(mode) }))),
      this.meter,
      h("span", { class: "flow-spacer" }),
      ...tools)
  }

  size() {
    const bytes = this.bytes()
    return `${bytes < 1024 ? `${bytes} B` : `${(bytes / 1024).toFixed(1)} KB`} of ${MAX_KB} KB`
  }

  bytes() {
    return new TextEncoder().encode(this.fieldTarget.value).length
  }

  tooLarge() {
    return this.bytes() > MAX_KB * 1024
  }

  // ---------- Send test ----------

  // What a result was made of, to tell when it is about something else.
  version() {
    return `${this.destinationTarget.value} ${this.fieldTarget.value}`
  }

  subject() {
    return `${this.selectedEvent()?.event.id} ${this.version()}`
  }

  // Sends the selected event for real, through the transform as it is here, and shows the answer in Output.
  async sendTest() {
    const { state } = this
    const subject = this.subject()
    Object.assign(state, { testing: true, test: null })
    this.testTarget.disabled = true
    this.showPane({ currentTarget: this.tabTargets.find((tab) => tab.dataset.pane === "output") })
    this.outputPane.render()
    try {
      const answer = this.tooLarge()
        ? { status: "error", title: "The test failed", text: TOO_LARGE }
        : await ask(this.chosen.dataset.testUrl, { transform: this.fieldTarget.value, event_id: this.selectedEvent().event.id })
      state.test = { subject, ...answer }
    } catch {
      state.test = { subject, status: "error", title: "The test failed", text: "postie did not answer. Reload the page and try again." }
    }
    state.testing = false
    this.testTarget.disabled = !this.selectedEvent()
    this.askAgain() // since a test can open the issue that this event comments on from now on
    this.outputPane.render()
    this.outputPane.test.scrollIntoView({ block: "nearest" })
  }

  // ---------- the form ----------

  changeSource() {
    this.load()
  }

  // A flow for another kind of destination keeps what the new one can send. The first flow gives way to its starter.
  // What the user made for a kind comes back with that kind, since a flow does not survive the way there and back.
  changeDestination() {
    const { state, destination: from, kind, edge } = this
    const written = state.converted && sameFlow(state.flow, state.writtenFrom)
    const asWritten = written && state.code === Codegen.generate(state.writtenFrom, edge)
    this.useDestination()
    if (this.kind !== kind) {
      this.notice("") // of the move before this one
      const untouched = this.starter && sameFlow(state.flow, this.starter)
      const own = this.fieldTarget.value !== this.carried && !(untouched && (!this.isCode || asWritten))
      const { mode, flow, code, thread, writtenFrom, converted } = state
      if (own) this.left[kind] = structuredClone({ mode, flow, code, thread, writtenFrom, converted })
      const left = this.left[this.kind]
      if (left) {
        Object.assign(state, structuredClone(left))
        if (own) this.notice(`This is the transform you had for ${this.destination.title}. Switch back to ${from.title} for the one you just left.`)
      } else {
        const { flow: moved, lost } = convert(state.flow, from, this.destination)
        state.flow = moved
        if (untouched) this.starter = compact(state.flow)
        this.offerStarter()
        if (asWritten) this.write()
        else {
          if (written) state.writtenFrom = compact(state.flow)
          // The helpers that every kind has go by the name of the kind.
          if (from.helper && this.destination.helper) state.code = state.code?.replace(new RegExp(`\\b${from.helper}\\.(?=(text|link|person|date)\\()`, "g"), `${this.destination.helper}.`)
        }
        // Code that a person wrote still has its mention, and Output says what is wrong with it.
        if (lost.length && (!this.isCode || asWritten)) this.notice(`${this.destination.title} has no ${lost.join(" and no ")}, so the message goes without. Switch back to ${from.title} and it is there again.`)
      }
      Object.assign(state, { results: [], ranWith: null, request: null })
      this.save()
      this.carried = left ? null : this.fieldTarget.value
    }
    this.changed({ rerender: true })
  }

  keepLarge(event) {
    if (!this.tooLarge()) return
    event.preventDefault()
    this.notice(TOO_LARGE)
  }

  // Enter in a field of the editor does not submit the form.
  keepForm(event) {
    if (event.key === "Enter" && event.target.matches("input") && event.target.closest(".editor-panes, .editor-popover")) event.preventDefault()
  }

  showPane({ currentTarget }) {
    for (const tab of this.tabTargets) {
      tab.setAttribute("aria-selected", String(tab === currentTarget))
      tab.tabIndex = tab === currentTarget ? 0 : -1
    }
    this.element.dataset.pane = currentTarget.dataset.pane
  }

  // The arrow keys, Home and End move between the tabs and show the pane of the tab they reach.
  moveTab(event) {
    const tabs = this.tabTargets
    const at = tabs.indexOf(event.target)
    const to = { ArrowLeft: at - 1, ArrowRight: at + 1, Home: 0, End: tabs.length - 1 }[event.key]
    if (at < 0 || to === undefined) return
    event.preventDefault()
    const tab = tabs.at(to % tabs.length)
    tab.focus()
    this.showPane({ currentTarget: tab })
  }

  // ---------- a field dragged from the Input tree, and pills linked to it ----------

  dragField(event, path) {
    event.dataTransfer.setData(FIELD_TYPE, path)
    if (this.isCode) event.dataTransfer.setData("text/plain", Codegen.path(path))
    event.dataTransfer.effectAllowed = "copy"
  }

  draggedField(event) {
    return event.dataTransfer && event.dataTransfer.types.includes(FIELD_TYPE)
  }

  fieldOf(event) {
    return event.dataTransfer.getData(FIELD_TYPE)
  }

  linkFromTree(path) {
    this.unlink()
    this.pane.link(path)
    this.inputPane.markRow(path)
  }

  linkFromFlow(path) {
    this.unlink()
    this.inputPane.link(path)
    this.pane.markPath(path)
  }

  unlink() {
    for (const element of this.element.querySelectorAll(".is-linked")) element.classList.remove("is-linked")
  }
}
