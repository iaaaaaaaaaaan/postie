import { Controller } from "@hotwired/stimulus"
import "transform/core"
import "transform/rich_text"
import "transform/edges"
import "transform/codegen"
import "transform/reads"
import { h, tabs, useParts } from "editor/dom"
import { NONCE, normalize, compact, sameFlow, convert } from "editor/model"
import { InputPane } from "editor/input"
import { FlowPane } from "editor/flow"
import { CodePane } from "editor/code"
import { OutputPane } from "editor/output"
import { ThreadSetting } from "editor/thread"
import { History } from "editor/history"
import { Popover } from "editor/menus"
import { ask } from "editor/server"
import { swallowPressesHere } from "second_press"
import { begin, all, best, show, add, untried } from "editor/examples"
import { goes } from "editor/kinds"

const { PostieCore: Core, PostieEdges: Edges, PostieCodegen: Codegen, PostieReads: Reads } = globalThis

const FIELD_TYPE = "application/x-postie-field"
const MAX_KB = 64
const NEAR_KB = 48 // from here on a person sees how much room is left
// The server says so too, but it reads no request that is far larger, and the page would have no answer.
const TOO_LARGE = `The transform is larger than ${MAX_KB} KB.`
const PAUSE = 300 // milliseconds without typing, before the server runs the code
const OLDER = 10 // events, as in Sources::EventsController
const LOOK_AGAIN = 2000 // milliseconds, while the source has no events

let submitted = null // what the editor had when the user saved. The page comes back without it when the server refuses that.

// The editor of a connection: the recent events of its source (Input), the flow (Transform) and what
// the flow makes of the selected event (Output). The flow runs in the page on every change, with the
// same files the server runs, and the hidden field holds it for Save. The server runs a transform in
// JavaScript, since the page lets no text run as code, and makes the request that Output shows.
export default class extends Controller {
  static targets = [ "field", "source", "destination", "ends", "input", "flow", "output", "parts", "popover", "tab", "notice", "test", "history", "fix", "refusal", "bursts", "bundle", "bundleSize", "bundleHint", "bundlePreview", "going" ]
  static values = { new: Boolean, starter: Boolean, people: Array, lost: Number, moved: Object, away: Object, refused: Boolean }

  connect() {
    useParts(this.partsTarget)
    this.people = this.peopleValue // read from the page once, since every pill asks for them
    const { work, past, event, ...rest } = (this.refusedValue && submitted) || this.awayValue
    submitted = null
    this.useDestination(work?.kind)
    const stored = JSON.parse(this.fieldTarget.value) || {}
    this.state = { groups: [], events: [], results: [], selected: 0, loading: true, pills: "values" }
    this.use({ kind: this.kind, transform: stored })
    this.starter = this.starterValue ? structuredClone(stored) : null // a copy, since the editor changes the flow in place
    this.left = {} // by kind of destination, what the user made for it
    this.sent = [] // the ids of the events that the saved code sends, as far as the server ran it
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
    const query = new URLSearchParams(location.search)
    if (!work && query.has("fix")) this.fix()
    const linked = !event && Number(query.get("event_id"))
    // An event without a field that the message reads shows what went wrong, and what a change makes of it.
    this.load(event || linked || this.lostValue).then(() => {
      if (linked && !this.state.failed && this.selectedEvent()?.event.id !== linked) this.notice(`postie cannot show event ${linked} here, so another one is selected.`)
    })
  }

  disconnect() {
    this.request?.abort()
    this.question?.abort()
    clearTimeout(this.pause)
    this.inputPane.destroy()
    this.flowPane.destroy()
    clearTimeout(this.noticeTimer)
  }

  // The Back button of the browser shows a copy of the page, which Turbo makes when the user leaves. It takes along what
  // the page does not show, so that the user finds everything as it was.
  putAway() {
    this.awayValue = this.belongings()
  }

  // Turbo keeps no copy of a page whose form went out. So its address says from now on which event was selected, and what a
  // new connection joins, and Back and a reload lead to that event in the connection that was made.
  // Any other form here leaves another button at the place of its own, or brings what is below up to it.
  submit({ target }) {
    if (target.id !== "connection-form") return swallowPressesHere()

    submitted = this.belongings()
    const { event } = submitted
    this.address = location.href
    history.replaceState(history.state, "", `?${new URLSearchParams({ ...(this.newValue && { source_id: this.sourceTarget.value, destination_id: this.destinationTarget.value }), ...(event && { event_id: event }) })}`)
  }

  // A refused connection gives the page its address back, so that Back finds what the person wrote. When a person leaves before
  // the answer, success is undefined, and the address is that of another page.
  submitEnd({ target, detail: { success } }) {
    if (target.id === "connection-form" && success === false) history.replaceState(history.state, "", this.address)
  }

  belongings() {
    const { kept, known } = this.history
    return { work: this.work(), starter: this.starter, left: this.left, sent: this.sent, event: this.selectedEvent()?.event.id, past: { kept, known } }
  }

  // Markup of a destination gets a marker with the page's nonce. A marker never leaves the page, since
  // finalize turns it into markup or escapes it.
  // While none is chosen, the draft stays one for the kind that it was made for.
  useDestination(made = this.kind) {
    this.kind = this.chosen.dataset.kind || made || this.destinationTarget.options[1].dataset.kind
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

  // The first in the list is none, when the one that a person had chosen is gone.
  get chosen() { return this.destinationTarget.selectedOptions[0] }
  get hasDestination() { return this.destinationTarget.value !== "" }
  get hasSource() { return this.sourceTarget.value !== "" }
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
    Object.assign(this.state, { mode: code === null ? "visual" : "javascript", code, thread: typeof thread === "string" ? thread : "", flow, converted: false, writtenFrom: code === null ? null : compact(flow), results: [], request: null })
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
    Object.assign(state, structuredClone(work), { results: [], request: null })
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
      results: [], request: null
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

  // The recent events, the newest of each kind, and the one that is `asked` for.
  async load(asked) {
    this.request?.abort()
    const request = this.request = new AbortController()
    const option = this.sourceTarget.selectedOptions[0], { hasSource } = this
    Object.assign(this.state, { loading: hasSource, failed: false, sourceName: hasSource ? option.textContent : "the source", groups: [], events: [], results: [], selected: 0 })
    this.render()
    if (!hasSource) return
    try {
      const { hook_url: hookUrl, none, groups } = await this.fetchEvents(asked && { event_id: asked })
      Object.assign(this.state, { loading: false, hookUrl, none, groups: begin(groups) })
    } catch (error) {
      if (request.signal.aborted) return
      Object.assign(this.state, { loading: false, failed: true })
    }
    this.start({ asked })
  }

  // A flow in which a person `works` stays as they have it, and only shows what it does with the events.
  start({ asked, works = false } = {}) {
    this.gather()
    const found = this.state.events.findIndex(({ event }) => event.id === asked)
    this.choosing = found < 0
    this.state.selected = Math.max(0, found)
    if (!works) this.offerStarter()
    this.render({ loaded: true, stays: works || this.isCode })
    if (!this.isCode || !this.choosing) this.settle()
    if (!this.state.events.length && !this.state.failed) this.lookAgain()
  }

  // The first events of a source show by themselves. A button of the flow keeps its focus when that is drawn anew, so nobody on
  // one works there.
  lookAgain() {
    const { signal } = this.request
    setTimeout(async () => {
      if (signal.aborted) return
      if (document.hidden) return this.lookAgain()
      const { groups, status } = await this.fetchEvents().catch(({ cause }) => ({ groups: [], status: cause }))
      if (signal.aborted) return
      if (status < 500) { // The source or the session is gone. Any other failure can pass, such as that of a server that restarts.
        this.state.failed = true
        return this.render({ stays: true })
      }
      if (!groups.some(({ events }) => events.length)) return this.lookAgain()

      const { activeElement } = document
      this.state.groups = begin(groups)
      this.start({ works: this.popover.isOpen || (this.flowTarget.contains(activeElement) && !activeElement.matches("button")) })
      this.notice("The first event is here.", { shows: true })
      if (document.activeElement === document.body && activeElement !== document.body) this.inputPane.reveal().focus({ preventScroll: true })
      if (!activeElement.value) this.popover.refresh() // with the fields of the event. A search that began has them with its next letter.
    }, LOOK_AGAIN)
  }

  // The selected event is the one to start with.
  async settle() {
    this.choosing = false
    await this.open(this.groupOf(this.selectedEvent()))
    this.inputPane.cut()
  }

  async fetchEvents(query) {
    const { eventsUrl } = this.sourceTarget.selectedOptions[0].dataset
    const response = await fetch(query ? `${eventsUrl}?${new URLSearchParams(query)}` : eventsUrl, { headers: { accept: "application/json" }, signal: this.request.signal })
    if (!response.ok) throw new Error(response.statusText, { cause: response.status })
    return response.json()
  }

  // All events of the groups, newest first, each with the result that it had.
  gather() {
    const { state } = this, selected = this.selectedEvent()
    const results = new Map(state.events.map((input, i) => [ input, state.results[i] ]))
    const events = all(state.groups)
    Object.assign(state, { events, results: events.map((input) => results.get(input)), selected: Math.max(0, events.indexOf(selected)) })
  }

  groupOf(input) {
    return this.state.groups.find(({ events }) => events.includes(input))
  }

  // Opens the kind of the selected event, which stays in sight.
  async open(group) {
    if (group && !group.open) {
      Object.assign(group, { open: true, kept: this.selectedEvent() })
      await this.showMore(group)
    }
    this.inputPane.reveal()
  }

  close(group) {
    group.open = false
    this.inputPane.drawEvents()
  }

  showOlder(group) {
    return group.loading ? undefined : this.showMore(group, OLDER)
  }

  // Shows what is here at once, and gets the rest from the server.
  async showMore(group, more) {
    const query = show(group, more)
    group.loading = Boolean(query)
    this.inputPane.drawEvents()
    if (!query) return
    const { signal } = this.request
    try {
      add(group, await this.fetchEvents(query))
    } catch {
      if (signal.aborted) return
      group.shown -= query.count
      this.notice("postie could not load older events. Try again.")
    }
    group.loading = false
    this.gather()
    this.hold(() => {
      this.run(0)
      this.inputPane.drawEvents()
      this.paint()
    })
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
    return this.nameOf(input) || (this.state.hookUrl === null ? "New item" : "Webhook")
  }

  // What the sender calls an event, or nothing.
  nameOf(input) {
    return Edges.sourceOf(input).describe(input) || this.groupOf(input)?.topic
  }

  select(input) {
    this.choosing = false
    this.state.selected = this.state.events.indexOf(input)
    this.inputPane.paintEnvelope()
    this.askServer(0)
    this.paint()
  }

  // Whether an event gets through, so that Output has a message or says what is wrong with it.
  passes(input) {
    const result = this.state.results[this.state.events.indexOf(input)]
    return Boolean(result) && result.status !== "skip"
  }

  // The event to start with.
  choose() {
    const { state } = this, event = best(state.events, (input) => this.passes(input))
    state.selected = Math.max(0, state.events.indexOf(event))
    return Boolean(event) && this.passes(event)
  }

  // The events that go through the connection as it is saved, as far as the page knows. It runs saved steps itself. What saved code
  // does, the server said before the person changed it.
  get going() {
    const { saved } = this.history, { outdated } = this
    if (saved?.source !== Number(this.sourceTarget.value)) return []
    const sends = saved.transform.mode === "javascript" ? ({ event }) => this.sent.includes(event.id)
      : (input) => Edges.deliver(saved.kind, saved.transform, input, NONCE, { people: this.people }).status === "send"
    return this.state.events.filter((input) => sends(input) && !outdated.includes(input))
  }

  // ---------- running ----------

  // Code says nothing about the events, so its box `stays` when they arrive, with the focus of whoever types in it.
  render({ loaded = false, stays = false } = {}) {
    this.hold(() => {
      this.run(loaded ? 0 : PAUSE)
      this.inputPane.render()
      if (stays) this.pane.paint()
      else this.pane.render()
      this.thread.render()
      this.renderDraft()
      this.outputPane.render()
    })
  }

  // What the page says about the draft: which version it is, whether it still reads a field that is gone, and whether there is an
  // event to send with it.
  renderDraft() {
    this.history.render()
    this.renderTest()
    if (this.hasEndsTarget) this.renderEnds()
    if (this.hasFixTarget) this.fixTarget.disabled = this.reads(JSON.parse(this.fixTarget.dataset.moves))
  }

  // What a new connection joins, or the end that it still needs.
  renderEnds() {
    const ends = [ this.sourceTarget, this.destinationTarget ], open = ends.find(({ value }) => !value)
    this.endsTarget.textContent = (open ? [ open ] : ends).map((end) => end.selectedOptions[0].textContent).join(" to ")
  }

  // While a test runs, its button is off and yet keeps the keyboard, which a disabled one loses.
  renderTest() {
    for (const button of this.testTargets) {
      button.disabled = !this.selectedEvent() || !this.hasDestination
      button.ariaDisabled = this.state.testing ? "true" : null
    }
  }

  // postie can say by itself how the connection is while a person works below. Its state has room beside the name. The words
  // under that come and go with the next visit, so the panes stay where they are. On a phone the state is under the name too, and
  // the words have the button that a paused connection waits for.
  holdWords({ target, detail: { newElement } }) {
    if (!target.matches(".page-header") || matchMedia("(width < 768px)").matches) return
    const [ now, next ] = [ target, newElement ].map((header) => header.querySelector(".page-header-words"))
    if (next && (!now || now.hidden)) {
      next.hidden = true
      newElement.querySelector(".badge").title = next.querySelector("p").textContent
    } else if (now && !now.hidden && !next) {
      newElement.append(now.cloneNode(true))
      newElement.lastElementChild.toggleAttribute("data-over", true)
    }
  }

  // Only postie answers with a head. While it restarts, an error page comes, and the head stays as it was.
  keepHead(event) {
    event.preventDefault()
    this.notice("postie did not answer. Try again.")
  }

  // To pause or resume draws the head of the page anew.
  testTargetConnected() {
    if (this.state) this.renderTest()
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
    if (this.choosing) this.settle()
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

  run(wait) {
    const { state } = this
    if (!this.isCode) state.results = state.events.map((input) => Edges.deliver(this.kind, { ...state.flow, ...this.threading }, input, NONCE, { people: this.people, preview: true }))
    if (this.choosing && !this.isCode) this.choose()
    this.askServer(wait)
    this.renderTest()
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
    this.renderSize()
    if (this.refused && !this.tooLarge()) {
      this.refused.remove()
      this.refused = null
    }
  }

  // Asks the server for the request of the selected event, for a destination that shows it, and for the result of each
  // event on which the code did not run yet, some at a time. An answer that comes after the next question is dropped.
  askServer(wait = PAUSE) {
    this.question?.abort()
    clearTimeout(this.pause)
    const { state } = this
    const selected = this.selectedEvent()
    Object.assign(state, { asking: Boolean(selected) && this.hasDestination && (this.isCode || this.destination.frame !== "chat"), unanswered: false })
    if (!state.asking) return
    const question = this.question = new AbortController()
    const version = this.version()
    let events = this.isCode ? untried(state.events, state.results, version, selected) : [ selected ]
    this.pause = setTimeout(async () => {
      try {
        while (events.length) {
          const { results } = this.tooLarge()
            ? { results: (this.isCode ? state.events : events).map(({ event }) => ({ id: event.id, logs: [], status: "error", message: TOO_LARGE })) }
            : await ask(this.chosen.dataset.previewUrl, { transform: this.fieldTarget.value, event_id: selected.event.id, event_ids: events.map(({ event }) => event.id) }, question.signal)
          for (const { request, ...result } of results) {
            if (request) state.request = { id: result.id, ...request }
            // Only the server knows a limit such as that of the headers, so it can refuse what a flow made. The run was the same.
            const at = state.events.findIndex(({ event }) => event.id === result.id)
            if (this.isCode || result.status === "error") state.results[at] = { trace: state.results[at]?.trace, ...result, ranWith: version }
          }
          if (this.history.isSaved) this.sent.push(...results.filter(({ status }) => status === "send").map(({ id }) => id))
          events = this.isCode && results.length ? untried(state.events, state.results, version) : []
          state.asking = events.length > 0
          if (this.choosing && (this.choose() || !events.length)) {
            this.settle()
            return this.select(this.selectedEvent())
          }
          this.paint()
        }
      } catch (error) {
        if (question.signal.aborted) return
        Object.assign(state, { asking: false, unanswered: state.results[state.selected]?.ranWith !== version })
        this.paint()
      }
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
    Object.assign(state, { mode, results: [] })
    this.changed({ rerender: true })
    this.focusTransform()
  }

  // After a change that takes away what had the focus. A narrow screen can show another pane.
  focusTransform() {
    const mode = this.flowTarget.querySelector(`[data-tab="${this.state.mode}"]`)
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
    this.meter = h("span", { class: "note editor-size", title: `A transform takes at most ${MAX_KB} KB` })
    this.renderSize()
    return h("header", { class: "editor-pane-header" },
      h("h2", { class: "editor-pane-title", text: "Transform" }),
      tabs({ "aria-label": "Transform with" }, [ [ "visual", "Visual" ], [ "javascript", "JavaScript" ] ], this.state.mode, (mode) => this.useMode(mode)),
      this.meter,
      ...tools)
  }

  // Only near its limit does it matter how large a transform is.
  renderSize() {
    if (!this.meter) return
    const size = this.bytes() / 1024
    this.meter.textContent = size < NEAR_KB ? "" : `${size.toFixed(1)} KB of ${MAX_KB} KB`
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
    if (state.testing) return

    const subject = this.subject()
    Object.assign(state, { testing: true, test: null })
    this.renderTest()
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
    this.renderTest()
    this.askServer(0) // since a test can open the issue that this event comments on from now on
    this.outputPane.render()
    this.outputPane.test.scrollIntoView({ block: "nearest" })
  }

  // ---------- the form ----------

  // What postie said of the one that was refused is no longer true of this one.
  forgive(select) {
    select.removeAttribute("aria-invalid")
    select.closest(".field").querySelector(".field-error")?.remove()
  }

  // The first message for the source before can say nothing about the events of this one.
  changeSource() {
    this.forgive(this.sourceTarget)
    this.state.events = []
    this.offerStarter()
    this.load()
  }

  // A flow for another kind of destination keeps what the new one can send. The first flow gives way to its starter.
  // What the user made for a kind comes back with that kind, since a flow does not survive the way there and back.
  changeDestination() {
    this.forgive(this.destinationTarget)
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
      Object.assign(state, { results: [], request: null })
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

  // Save asks before it stops all that goes now. What code does, the page may not know yet, and then it does not ask.
  askFirst(event) {
    const { state } = this
    if (event.defaultPrevented || event.submitter.closest("dialog") || state.results.some((result) => result?.status === "send")) return
    if (this.isCode && untried(state.events, state.results, this.version()).length) return
    const { going } = this
    if (!going.length) return
    event.preventDefault()
    this.goingTarget.textContent = goes(state.groups, (input) => going.includes(input))
    this.dispatch("stop", { target: this.goingTarget })
  }

  changeBundle() {
    for (const size of this.bundleSizeTargets) size.disabled = !this.bundleTarget.checked
    this.outputPane.bursts()
  }

  // One message for these results, oldest first, as the server makes it of a burst that went on for so many seconds.
  bundle(results, seconds) {
    return Edges.bundle(this.kind, results.map((result) => Edges.line(this.kind, result)), { source: this.state.sourceName, seconds })
  }

  // Enter in a field of the editor does not submit the form. One that is held down on Send test sends no other message.
  keepForm(event) {
    const { key, repeat, target } = event
    if (key === "Enter" && ((target.matches("input") && target.closest(".editor-panes, .editor-popover")) || (repeat && this.testTargets.includes(target)))) event.preventDefault()
  }

  showPane({ currentTarget }) {
    for (const tab of this.tabTargets) {
      tab.setAttribute("aria-selected", String(tab === currentTarget))
      tab.tabIndex = tab === currentTarget ? 0 : -1
    }
    this.element.dataset.pane = currentTarget.dataset.pane
    if (currentTarget.dataset.pane === "input") this.inputPane.reveal()?.scrollIntoView({ block: "nearest" })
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
