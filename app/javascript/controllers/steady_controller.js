import { Controller } from "@hotwired/stimulus"

// A press can leave less in a row, such as no button. The row keeps its height then, so that a second press at the same place
// is not on the next one. It lets go when the page reads itself again and the person is somewhere else.
export default class extends Controller {
  hold() {
    this.element.style.minBlockSize = `${this.element.getBoundingClientRect().height}px`
  }

  keep(event) {
    const { target, detail: { attributeName } } = event
    if (target === this.element && attributeName === "style" && target.contains(document.activeElement)) event.preventDefault()
  }
}
