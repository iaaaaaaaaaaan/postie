import { Controller } from "@hotwired/stimulus"
import { swallowSecondPress } from "second_press"

export default class extends Controller {
  static targets = [ "dialog" ]
  static values = { open: Boolean }

  connect() {
    if (this.openValue) this.open()
  }

  // Safari draws a ring around what a dialog focuses, also for a person who opened it with a mouse or a finger.
  open() {
    const shown = document.activeElement.matches(":focus-visible")
    this.dialogTarget.showModal()

    const focused = this.dialogTarget.querySelector(":focus-visible")
    if (focused && !shown) {
      focused.blur()
      focused.focus({ focusVisible: false })
    }
  }

  close() {
    this.dialogTarget.close()
    swallowSecondPress()
  }
}
