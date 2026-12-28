import { Controller } from "@hotwired/stimulus"
import { changePill, elementFrom, pillOf, removePill } from "pill_text"
import { swallowSecondPress } from "second_press"

const PAUSE = 300 // milliseconds without a key

// The pills that postie draws. A person drags one from the event, or presses one to see what else it can be.
export default class extends Controller {
  disconnect() {
    clearTimeout(this.timer)
  }

  // The pills of the rules are fields of the form too.
  write({ formData }) {
    for (const { dataset } of this.element.querySelectorAll("[data-part][data-name]")) formData.set(dataset.name, dataset.part)
  }

  drag({ currentTarget, dataTransfer }) {
    const row = currentTarget.closest("[data-path]")
    dataTransfer.setData("text/html", pillOf(row).outerHTML)
    dataTransfer.setData("application/x-postie-field", row.dataset.path)
    dataTransfer.effectAllowed = "copy"
  }

  open(event) {
    const pill = event.target.closest("[data-part]")
    if (!pill || (event.type === "keydown" && event.target !== pill)) return

    event.preventDefault()
    this.pill = pill
    this.address = event.params.address
    this.showMenu()
  }

  // One of the choices in the menu, which then shows what else there is.
  choose(event) {
    this.change(event)
    this.showMenu()
    swallowSecondPress()
  }

  change({ currentTarget }) {
    changePill(this.pill, currentTarget.dataset.pill)
    this.tell()
  }

  // A setting of a format goes into the pill at once, and the menu shows a moment later what comes of it. A person can have
  // closed it by then, or opened another one.
  set({ target, params: { format, setting } }) {
    const part = JSON.parse(this.pill.dataset.part)
    part.value.fns[format][setting] = setting === "url" ? { path: target.value, fns: [] } : target.value
    if (setting === "text" && !target.value) delete part.value.fns[format].text
    this.pill.dataset.part = JSON.stringify(part)
    this.tell()

    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      if (target.closest(":popover-open")) this.showMenu()
    }, PAUSE)
  }

  // The menu brings the pill with its words. One that a person changed meanwhile comes with the next menu.
  update({ target }) {
    const pill = target.querySelector("[data-pills-now]")?.dataset.pill
    if (pill && elementFrom(pill).dataset.part === this.pill?.dataset.part) changePill(this.pill, pill)
  }

  remove() {
    removePill(this.pill)
  }

  // The text for the items of a list can be too long for an address, and the menu does not need it.
  showMenu() {
    const part = JSON.parse(this.pill.dataset.part)
    const url = new URL(this.address, location.href)
    url.searchParams.set("part", JSON.stringify(part.t === "each" ? { ...part, parts: [] } : part))
    this.dispatch("menu", { detail: { url: url.href, opener: this.pill } })
  }

  tell() {
    this.pill.dispatchEvent(new InputEvent("input", { bubbles: true }))
  }
}
