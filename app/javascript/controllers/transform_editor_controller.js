import { Controller } from "@hotwired/stimulus"
import "transform/core"
import "transform/rich_text"
import "transform/edges"
import "transform/codegen"
import "transform/reads"
import { h, button, useIcons } from "editor/dom"
import { NONCE, normalize, compact, sameFlow, convert } from "editor/model"
import { InputPane } from "editor/input"
import { FlowPane } from "editor/flow"
import { CodePane } from "editor/code"
import { OutputPane } from "editor/output"
import { ThreadSetting } from "editor/thread"
import { History } from "editor/history"
import { Popover } from "editor/menus"
import { ask } from "editor/server"

const { PostieCore: Core, PostieEdges: Edges, PostieCodegen: Codegen, PostieReads: Reads } = globalThis

const FIELD_TYPE = "application/x-postie-field"
const MAX_KB = 64
// The server says so too, but it reads no request that is far larger, and the page would have no answer.
const TOO_LARGE = `The transform is larger than ${MAX_KB} KB.`
const PAUSE = 300 // milliseconds without typing, before the server runs the code

let submitted = null // what the editor had when the user saved. The page comes back without it when the server refuses that.

// The editor of a connection: the recent events of its source (Input), the flow (Transform) and what
// the flow makes of the selected event (Output). The flow runs in the page on every change, with the
// same files the server runs, and the hidden field holds it for Save. The server runs a transform in
// JavaScript, since the page lets no text run as code, and makes the request that Output shows.
export default class extends Controller {
  static targets = [ "field", "source", "destination", "input", "flow", "output", "icons", "popover", "tab", "notice", "test", "history", "fix", "refusal", "bursts", "bundle", "bundleSize", "bundleHint", "bundlePreview" ]
  static values = { new: Boolean, starter: Boolean, people: Array, lost: Number, moved: Object, away: Object, refused: Boolean }

  connect() {
    useIcons(this.iconsTarget)
    this.people = this.peopleValue // read from the page once, since every pill asks for them
    this.useDestination()
    const stored = JSON.parse(this.fieldTarget.value) || {}
    this.state = { events: [], results: [], selected: 0, loading: true, pills: "values" }
    this.use({ kind: this.kind, transform: stored })
    this.starter = this.starterValue ? structuredClone(stored) : null // a copy, since the editor changes the flow in place
    this.left = {} // by kind of destination, what the user made for it
    const { work, past, ...rest } = (this.refusedValue && submitted) || this.awayValue
    submitted = null
    if (work) {
      this.resume(work)
      Object.assign(this, rest)
    }
    this.popover = new Popover(this.popoverTarget)
    this.thread = new ThreadSetting(this)
    this.history = new History(this, this.historyTarget, past)
    this.inputPane = new InputPane(this, this.inputTarget)
    this.flowPane = new FlowPane(this, this.flowTarget)
    this.codePane = new CodePane(this, this.flowTarget)
    this.outputPane = new OutputPane(this, this.outputTarget)
    if (!work && new URLSearchParams(location.search).has("fix")) this.fix()
    this.load()
  }

  disconnect() {
    this.request?.abort()
    this.question?.abort()
    clearTimeout(this.pause)
    this.flowPane.destroy()
    clearTimeout(this.noticeTimer)
  }

  // The Back button of the browser shows a copy of the page, which Turbo makes when the user leaves. It takes along what
  // the page does not show, so that the user finds everything as it was.
  putAway() {
    this.awayValue = this.belongings()
  }

  // The address of a new connection says what it joins from now on, so that Back and a reload lead to the one that was made.
  submit() {
    submitted = this.belongings()
    if (!this.newValue) return

    this.address = location.href
    history.replaceState(history.state, "", `?${new URLSearchParams({ source_id: this.sourceTarget.value, destination_id: this.destinationTarget.value })}`)
  }

  // A refused connection gives the page its address back, so that Back finds what the person wrote. When a person leaves before
  // the answer, success is undefined, and the address is that of another page.
  submitEnd({ detail: { success } }) {
    if (this.newValue && success === false) history.replaceState(history.state, "", this.address)
  }

  belongings() {
    const { kept, known } = this.history
    return { work: this.work(), starter: this.starter, left: this.left, past: { kept, known } }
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

  // A short message about something the editor did not do. One about what it `shows` by itself is for a screen reader only.
  notice(text, { shows = false } = {}) {
    this.noticeTarget.textContent = text
    this.noticeTarget.classList.toggle("visually-hidden", shows)
    clearTimeout(this.noticeTimer)
    this.noticeTimer = setTimeout(() => { this.noticeTarget.textContent = "" }, 6000)
  }

  // Puts a transform into the editor. A flow that the editor cannot show, from a request that did not come from it, gives
  // way to the starter. One for another kind of destination keeps what this one can send, and the mentions that it had to
  // leave out come back.
  use({ kind, transform: { thread, ...stored } }) {
    const from = Edges.destinations[kind]
    const shown = Array.isArray(stored.steps) && !Core.validate(stored, Edges.edge(kind, NONCE, this.peopleValue))
    const own = shown ? stored : Edges.starter(this.kind, Edges.sources.generic)
    const { flow, lost } = shown && kind !== this.kind ? convert(own, from, this.destination) : { flow: normalize(own, this.destination), lost: [] }
    const code = stored.mode === "javascript" && typeof stored.code === "string" ? this.renameHelper(stored.code, from) : null
    Object.assign(this.state, { mode: code === null ? "visual" : "javascript", code, thread: typeof thread === "string" ? thread : "", flow, converted: false, writtenFrom: code === null ? null : compact(flow), results: [], ranWith: null, request: null })
    return lost
  }

  // The draft that a transform would make here.
  draftOf(version) {
    const { state } = this
    this.state = { ...state }
    this.use(version)
    const draft = this.draft()
    this.state = state
    return draft
  }

  // All that the user made here, also the code behind the steps.
  work() {
    const { mode, flow, code, thread, writtenFrom, converted } = this.state
    return structuredClone({ kind: this.kind, mode, flow, code, thread, writtenFrom, converted })
  }

  // Work for another kind of destination keeps what this one can send.
  resume({ kind, ...work }) {
    const { state } = this, from = Edges.destinations[kind]
    Object.assign(state, structuredClone(work), { results: [], ranWith: null, request: null })
    if (kind === this.kind) return
    state.flow = convert(state.flow, from, this.destination).flow
    if (state.code !== null) state.code = this.renameHelper(state.code, from)
  }

  // Code of a person behind the steps. Code that postie wrote is not kept there, since it can write that again.
  get hidesCode() { return !this.isCode && this.state.code !== null }

  useVersion({ currentTarget }) { this.history.use(currentTarget.closest("[data-version]")) }
  restoreDraft() { this.history.restore() }

  // The helpers that every kind has go by the name of the kind.
  renameHelper(code, from) {
    const { helper } = this.destination
    return from.helper && helper && from.helper !== helper ? code.replace(new RegExp(`\\b${from.helper}\\.(?=(text|link|person|date)\\()`, "g"), `${helper}.`) : code
  }

  // ---------- fields that the source stopped sending ----------

  // Whether the draft reads none of these fields from its old place, as far as postie can change it.
  reads(moves) {
    const draft = JSON.parse(this.draft())
    return JSON.stringify(Reads.move(draft, moves)) === JSON.stringify(draft)
  }

  // Reads those fields from their new places, in the steps as well as in the code, whichever of them shows.
  fix() {
    if (!this.hasFixTarget) return
    const { state } = this, { moves, names } = this.fixTarget.dataset
    const moved = (transform) => Reads.move(transform, JSON.parse(moves))
    const written = state.converted && state.code === Codegen.generate(state.writtenFrom, this.edge)
    Object.assign(state, {
      flow: normalize(moved(compact(state.flow)), this.destination), writtenFrom: state.writtenFrom && moved(state.writtenFrom),
      code: state.code === null ? null : moved({ mode: "javascript", code: state.code }).code, thread: moved({ ...this.threading, steps: [] }).thread ?? state.thread,
      results: [], ranWith: null, request: null
    })
    if (written) this.write()
    this.changed({ rerender: true })
    this.focusTransform()
    this.notice(`The draft reads ${names} now. The connection changes when you save.`)
  }

  // The recent events from before a field moved, which the draft now reads from its new place. What becomes of them says
  // nothing about the next ones.
  get outdated() {
    const moves = Object.entries(this.movedValue), draft = this.draft()
    if (!moves.length || !this.reads(this.movedValue) || !moves.some(([ , to ]) => draft.includes(Core.segments(to).at(-1)))) return []
    return this.state.events.filter((event) => moves.some(([ from, to ]) => Reads.has(event, from) && !Reads.has(event, to)))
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
      // An event without a field that the message reads shows what went wrong, and what a change makes of it.
      const selected = Math.max(0, events.findIndex(({ event }) => event.id === this.lostValue))
      Object.assign(this.state, { loading: false, hookUrl, events, leftOut, selected })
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

  // What the newest event comes from. Until the events are here, the page says it for the source that it came with.
  sourceOf() {
    const [ newest ] = this.state.events
    return newest ? Edges.sourceOf(newest) : Edges.sources[this.sourceTarget.selectedOptions[0].dataset.kind || "generic"]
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
    this.hold(() => {
      this.run()
      this.inputPane.render()
      if (loaded && this.isCode) this.pane.paint()
      else this.pane.render()
      this.thread.render()
      this.renderDraft()
      this.outputPane.render()
    })
  }

  // What the page says about the draft: which version it is, and whether it still reads a field that is gone.
  renderDraft() {
    this.history.render()
    if (this.hasFixTarget) this.fixTarget.disabled = this.reads(JSON.parse(this.fixTarget.dataset.moves))
  }

  paint() {
    this.hold(() => {
      this.inputPane.paintResults()
      this.pane.paint()
      this.thread.render()
      this.outputPane.render()
    })
  }

  // After every change of the flow: save it in the field, run it on every event, paint the results.
  changed({ rerender = false } = {}) {
    this.hold(() => {
      this.save()
      this.run()
      if (rerender) this.pane.render()
      else this.pane.paint()
      this.thread.render()
      this.renderDraft()
      this.inputPane.paintResults()
      this.outputPane.render()
    })
  }

  // The flow stays as far down as the person was. A new drawing starts at its top, and WebKit scrolls it up when it lays
  // out a change of several panes while a part of the flow is missing.
  hold(change) {
    const { flowPane } = this, scrolled = flowPane.body?.scrollTop ?? 0
    change()
    if (!this.isCode) flowPane.body.scrollTop = scrolled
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

  draft() {
    return JSON.stringify({ ...(this.isCode ? { mode: "javascript", code: this.state.code } : compact(this.state.flow)), ...this.threading })
  }

  save() {
    this.fieldTarget.value = this.draft()
    if (this.meter) this.meter.textContent = this.size()
    if (this.refused && !this.tooLarge()) {
      this.refused.remove()
      this.refused = null
    }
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

  // The flow becomes code once, and again only after one of them changed, so going back and forth loses nothing.
  useMode(mode) {
    const { state } = this
    if (mode === state.mode) return
    if (mode === "javascript" && !(state.writtenFrom && sameFlow(state.flow, state.writtenFrom))) {
      const fault = Core.validate(compact(state.flow), this.edge)
      if (fault) return this.notice(fault.message)
      if (this.hidesCode) {
        this.history.keep({ ...this.work(), mode })
        this.notice("This is the code of the steps as they are now. Your own code is still here, under Back to your draft.")
      }
      this.write()
    }
    if (mode === "visual") {
      if (state.converted && state.code === Codegen.generate(state.writtenFrom, this.edge)) Object.assign(state, { code: null, writtenFrom: null, converted: false })
      else this.notice(`Code does not turn back into steps, so these ${state.converted ? "are as you left them" : "start over"}. Until you save, JavaScript still has your code.`)
    }
    Object.assign(state, { mode, results: [], ranWith: null })
    this.changed({ rerender: true })
    this.focusTransform()
  }

  // After a change that takes away what had the focus. A narrow screen can show another pane.
  focusTransform() {
    const mode = this.flowTarget.querySelector(`[data-mode="${this.state.mode}"]`)
    const target = mode.checkVisibility() ? mode : this.tabTargets.find((tab) => tab.tabIndex === 0)
    target.focus()
  }

  // "Got it" takes the alarm away, with the button.
  closedAlarm({ currentTarget, detail }) {
    if (detail.success && (currentTarget.contains(document.activeElement) || document.activeElement === document.body)) this.focusTransform()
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

  // The first message for the source before can say nothing about the events of this one.
  changeSource() {
    this.state.events = []
    this.offerStarter()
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
      if (own) this.left[kind] = { ...this.work(), kind }
      const left = this.left[this.kind]
      if (left) {
        this.resume(left)
        if (own) this.notice(`This is the transform you had for ${this.destination.title}. Switch back to ${from.title} for the one you just left.`)
      } else {
        const { flow: moved, lost } = convert(state.flow, from, this.destination)
        state.flow = moved
        if (untouched) this.starter = compact(state.flow)
        this.offerStarter()
        if (asWritten) this.write()
        else {
          if (written) state.writtenFrom = compact(state.flow)
          if (state.code) state.code = this.renameHelper(state.code, from)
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

  // The form says what the server would, in its place, for as long as the transform is too large.
  keepLarge(event) {
    if (!this.tooLarge()) return
    event.preventDefault()
    event.target.querySelector("#connection_transform_error")?.remove()
    this.refused = this.refusalTarget.content.firstElementChild.cloneNode(true)
    event.target.append(this.refused)
  }

  changeBundle() {
    for (const size of this.bundleSizeTargets) size.disabled = !this.bundleTarget.checked
    this.outputPane.bursts()
  }

  // One message for these results, oldest first, as the server makes it of a burst that went on for so many seconds.
  bundle(results, seconds) {
    return Edges.bundle(this.kind, results.map((result) => Edges.line(this.kind, result)), { source: this.state.sourceName, seconds })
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
