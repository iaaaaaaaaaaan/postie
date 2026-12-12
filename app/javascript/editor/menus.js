// One small menu at a time, next to what opened it. The page's popover element shows it in the top
// layer, closes it on Escape or a click elsewhere, and CSS anchors it to its opener.
import { h } from "editor/dom"

export class Popover {
  constructor(element) {
    this.element = element
    // Its buttons do not take focus, so the caret stays in a text and typing goes on after a choice.
    element.addEventListener("mousedown", (e) => { if (e.target.closest("button")) e.preventDefault() })
    element.addEventListener("toggle", (e) => {
      if (e.newState === "closed") this.closed()
    })
  }

  // build() gives the content; refresh() builds it again after a choice that keeps the menu open.
  open(anchor, label, build, { focus = false } = {}) {
    this.close()
    this.anchor = anchor
    this.build = build
    anchor.classList.add("editor-anchor")
    // The menu opens on the side of its opener that has more room, and fits there.
    const place = anchor.getBoundingClientRect()
    this.element.classList.toggle("is-above", place.top > innerHeight - place.bottom)
    this.element.setAttribute("aria-label", label)
    this.element.replaceChildren(...build())
    this.element.showPopover()
    if (focus) this.element.querySelector("input, select, button")?.focus()
  }

  refresh() {
    if (!this.isOpen) return
    const scroll = this.element.scrollTop
    this.element.replaceChildren(...this.build())
    this.element.scrollTop = scroll
  }

  close() {
    if (this.isOpen) this.element.hidePopover()
    this.closed()
  }

  closed() {
    this.anchor?.classList.remove("editor-anchor")
    this.anchor = null
  }

  get isOpen() {
    return this.element.matches(":popover-open")
  }
}

export const menuHead = (title, note) => h("div", { class: "editor-menu-head" }, h("strong", { text: title }), note ? h("span", { class: "editor-muted", text: note }) : null)

export const menuGroup = (title) => h("p", { class: "editor-menu-group", text: title })

export const menuRow = ({ class: extra = "", ...attributes }, ...children) => h("button", { type: "button", class: `editor-menu-row ${extra}`.trim(), ...attributes }, ...children)
