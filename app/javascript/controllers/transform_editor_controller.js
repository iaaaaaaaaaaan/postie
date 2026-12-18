import { Controller } from "@hotwired/stimulus"
import "transform/core"
import "transform/edges"
import { useIcons } from "editor/dom"
import { NONCE, normalize, compact, sameFlow, convert } from "editor/model"
import { InputPane } from "editor/input"
import { FlowPane } from "editor/flow"
import { OutputPane } from "editor/output"
import { Popover } from "editor/menus"

const { PostieCore: Core, PostieEdges: Edges } = globalThis

const FIELD_TYPE = "application/x-postie-field"

// The editor of a connection: the recent events of its source (Input), the flow (Transform) and what
// the flow makes of the selected event (Output). The flow runs in the page on every change, with the
// same files the server runs, and the hidden field holds it for Save.
export default class extends Controller {
  static targets = [ "field", "source", "destination", "input", "flow", "output", "icons", "popover", "tab", "notice" ]
  static values = { starter: Boolean }

  connect() {
    useIcons(this.iconsTarget)
    this.useDestination()
    this.state = { flow: normalize(this.storedFlow(), this.destination.main), events: [], results: [], selected: 0, loading: true, pills: "values" }
    this.starter = this.starterValue ? JSON.parse(this.fieldTarget.value) : null
    this.popover = new Popover(this.popoverTarget)
    this.inputPane = new InputPane(this, this.inputTarget)
    this.flowPane = new FlowPane(this, this.flowTarget)
    this.outputPane = new OutputPane(this, this.outputTarget)
    this.load()
  }

  disconnect() {
    this.request?.abort()
    this.flowPane.destroy()
    clearTimeout(this.noticeTimer)
  }

  // Markup of a destination gets a marker with the page's nonce. A marker never leaves the page, since
  // finalize turns it into markup or escapes it.
  useDestination() {
    this.kind = this.destinationTarget.selectedOptions[0].dataset.kind
    this.edge = Edges.edge(this.kind, NONCE)
    this.destination = Edges.destinations[this.kind]
  }

  // A short message about something the editor did not do.
  notice(text) {
    this.noticeTarget.textContent = text
    clearTimeout(this.noticeTimer)
    this.noticeTimer = setTimeout(() => { this.noticeTarget.textContent = "" }, 6000)
  }

  // The flow in the field. One that the editor cannot show, from a request that did not come from it,
  // gives way to the starter.
  storedFlow() {
    const flow = JSON.parse(this.fieldTarget.value)
    return flow && Array.isArray(flow.steps) && !Core.validate(flow, this.edge) ? flow : Edges.starter(this.kind, Edges.sources.generic)
  }

  // ---------- events ----------

  async load() {
    this.request?.abort()
    const request = this.request = new AbortController()
    const option = this.sourceTarget.selectedOptions[0]
    Object.assign(this.state, { loading: true, failed: false, sourceName: option.textContent, events: [], leftOut: 0, results: [], selected: 0 })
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
    this.render()
  }

  // A new connection that still has its first flow gets the starter of the source its events come from.
  offerStarter() {
    if (!this.starter || !sameFlow(this.state.flow, this.starter)) return
    this.starter = Edges.starter(this.kind, this.sourceOf())
    this.state.flow = normalize(JSON.parse(JSON.stringify(this.starter)), this.destination.main)
    this.save()
  }

  selectedEvent() {
    return this.state.events[this.state.selected]
  }

  sourceOf() {
    return Edges.sourceOf(this.state.events[0] || { headers: {} })
  }

  describe(input) {
    return Edges.sourceOf(input).describe(input) || "Webhook"
  }

  select(index) {
    this.state.selected = index
    this.inputPane.paintResults()
    this.inputPane.paintEnvelope()
    this.flowPane.paint()
    this.outputPane.render()
  }

  // ---------- running ----------

  render() {
    this.run()
    this.inputPane.render()
    this.flowPane.render()
    this.outputPane.render()
  }

  // After every change of the flow: save it in the field, run it on every event, paint the results.
  changed({ rerender = false } = {}) {
    this.save()
    this.run()
    if (rerender) this.flowPane.render()
    else this.flowPane.paint()
    this.inputPane.paintResults()
    this.outputPane.render()
  }

  run() {
    this.state.results = this.state.events.map((input) => Edges.deliver(this.kind, this.state.flow, input, NONCE, { preview: true }))
  }

  save() {
    this.fieldTarget.value = JSON.stringify(compact(this.state.flow))
  }

  // ---------- the form ----------

  changeSource() {
    this.load()
  }

  // A flow for another kind of destination keeps what the new one can send. The first flow gives way to its starter.
  changeDestination() {
    const from = this.destination
    this.useDestination()
    if (this.destination !== from) {
      const untouched = this.starter && sameFlow(this.state.flow, this.starter)
      this.state.flow = convert(this.state.flow, from, this.destination)
      if (untouched) this.starter = compact(this.state.flow)
      this.offerStarter()
    }
    this.changed({ rerender: true })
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
    this.flowPane.link(path)
    this.inputPane.markRow(path)
  }

  linkFromFlow(path) {
    this.unlink()
    this.inputPane.link(path)
    this.flowPane.markPath(path)
  }

  unlink() {
    for (const element of this.element.querySelectorAll(".is-linked")) element.classList.remove("is-linked")
  }
}
