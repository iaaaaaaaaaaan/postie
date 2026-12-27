import { Controller } from "@hotwired/stimulus"

// To open a kind of event shows what the flow does with one of them, unless one of them is chosen already.
export default class extends Controller {
  static targets = [ "best" ]

  pick() {
    if (this.element.open && !this.element.querySelector("[aria-current=true]")) this.bestTarget.click()
  }
}
