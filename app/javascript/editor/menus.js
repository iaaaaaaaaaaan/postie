// One small menu at a time, next to what opened it. The page's popover element shows it in the top
// layer, closes it on Escape or a click elsewhere, and CSS anchors it to its opener.
import { h, keepFocus } from "editor/dom"

export class Popover {
  constructor(element) {
    this.element = element
    // Its buttons do not take focus, so the caret stays in a text and typing goes on after a choice.
    element.addEventListener("mousedown", (e) => { if (e.target.closest("button")) e.preventDefault() })
    // The browser gives the focus back to what had it before the menu, unless a drawing of the page put a new opener there.
    element.addEventListener("beforetoggle", (e) => {
      if (e.newState === "open") this.before = document.activeElement
      else if (!this.before.isConnected && element.contains(document.activeElement)) this.anchor.focus()
    })
    element.addEventListener("toggle", (e) => {
      if (e.newState === "closed") this.closed()
    })
  }

  // build() gives the content; refresh() builds it again after a choice that keeps the menu open.
  open(anchor, label, build, { focus = false } = {}) {
    this.close()
    this.anchor = anchor
    this.build = build
    anchor.toggleAttribute("data-anchor", true)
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
    keepFocus(() => this.element.querySelectorAll("input, select, button:not(:disabled)"), () => {
      const scroll = this.element.scrollTop
      this.element.replaceChildren(...this.build())
      this.element.scrollTop = scroll
    })
  }

  // A drawing of the page puts a new opener in place of the old one: the menu moves to it, or closes.
  follow(root) {
    if (!this.isOpen || this.anchor.isConnected) return
    const key = this.anchor.dataset.menu
    const again = key && root.querySelector(`[data-menu="${key}"]`)
    if (!again) return this.close()
    again.toggleAttribute("data-anchor", true)
    this.anchor = again
  }

  close() {
    if (this.isOpen) this.element.hidePopover()
    this.closed()
  }

  closed() {
    this.anchor?.removeAttribute("data-anchor")
    this.anchor = null
  }

  get isOpen() {
    return this.element.matches(":popover-open")
  }
}

export const menuHead = (title, note) => h("div", { class: "editor-menu-head" }, h("strong", { text: title }), note ? h("span", { class: "editor-muted", text: note }) : null)

export const menuGroup = (title) => h("p", { class: "editor-menu-group", text: title })

export const menuRow = ({ class: extra = "", ...attributes }, ...children) => h("button", { type: "button", class: `editor-menu-row ${extra}`.trim(), ...attributes }, ...children)
