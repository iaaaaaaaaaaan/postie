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

  // A choice in the menu only says what it changes. The settings stand in the pill, also those that a person typed after
  // postie drew the menu.
  add({ params: { added, ahead } }) {
    this.shape((formats) => {
      const index = formats.findIndex(({ fn }) => ahead.includes(fn))
      return formats.toSpliced(index < 0 ? formats.length : index, 0, added)
    })
  }

  leaveOut({ params: { format } }) {
    this.shape((formats) => formats.filter((one) => one !== formatOf(formats, format)))
  }

  // The menu then shows what else there is.
  shape(change) {
    const { part } = this
    part.value.fns = change(part.value.fns)
    this.part = part
    this.showMenu()
    swallowSecondPress()
  }

  repeat({ params: { each } }) {
    this.part = { ...each, list: this.part.value }
  }

  // A setting of a format goes into the pill at once, and the menu shows a moment later what comes of it. A person can have
  // closed it by then, or opened another one.
  set({ target, params: { format, setting } }) {
    const { part } = this
    const shaped = formatOf(part.value.fns, format)
    if (!shaped) return

    shaped[setting] = setting === "url" ? { path: target.value, fns: [] } : target.value
    if (setting === "text" && !target.value) delete shaped.text
    this.part = part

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
    const { part } = this
    const url = new URL(this.address, location.href)
    url.searchParams.set("part", JSON.stringify(part.t === "each" ? { ...part, parts: [] } : part))
    this.dispatch("menu", { detail: { url: url.href, opener: this.pill } })
  }

  get part() {
    return JSON.parse(this.pill.dataset.part)
  }

  set part(part) {
    this.pill.dataset.part = JSON.stringify(part)
    this.pill.dispatchEvent(new InputEvent("input", { bubbles: true }))
  }
}

// The menu can be older than the pill, so it names a format: the first "replace", or the second.
function formatOf(formats, { fn, nth }) {
  return formats.filter((format) => format.fn === fn)[nth]
}
