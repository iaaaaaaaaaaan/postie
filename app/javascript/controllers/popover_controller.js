import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { swallowSecondPress } from "second_press"

// The one menu of a page that postie draws when a person opens it.
export default class extends Controller {
  static targets = [ "popover", "frame" ]

  open({ currentTarget, params: { url } }) {
    this.frameTarget.replaceChildren()
    this.popoverTarget.showPopover({ source: currentTarget })
    this.frameTarget.src = url
  }

  // While it is open, it only changes, so that a person keeps their place in it.
  load({ detail: { url, opener } }) {
    if (this.popoverTarget.matches(":popover-open")) this.frameTarget.src = url
    else this.open({ currentTarget: opener, params: { url } })
  }

  // An open menu has the focus, or its search has it. If a text kept it, the keyboard of a phone would cover the menu. None
  // comes with an autofocus from postie, because Turbo would give it the focus after an answer, although it is closed. A
  // question of the editor opens with the same event, and Safari would draw a ring around it.
  takeFocus({ target: menu }) {
    menu.autofocus = menu.matches("[popover]") && !menu.querySelector("[autofocus]")
  }

  // For a menu that says what is so already, such as which cases there are.
  tellAgain() {
    const isOpen = this.popoverTarget.matches(":popover-open")
    if (isOpen && this.frameTarget.querySelector("[data-tells-again]")) this.frameTarget.reload()
  }

  morph({ detail }) {
    const ignoreActiveValue = document.activeElement.matches("input")
    const { popoverTarget: menu } = this
    const { scrollTop } = menu

    detail.render = (now, next) => {
      Turbo.morphChildren(now, next, { ignoreActiveValue })
      if (menu.scrollTop === 0) menu.scrollTop = scrollTop // Safari begins at the top again.
    }
  }

  close({ target }) {
    target.closest("[popover]")?.hidePopover()
    swallowSecondPress()
  }
}
