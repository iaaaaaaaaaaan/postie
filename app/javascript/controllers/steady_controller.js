import { Controller } from "@hotwired/stimulus"

// A press can leave less in a row, such as no button. The row keeps its height then, so that the next press, at the same place
// or in another row, is where the person sees it. It lets go when the page reads itself again and the person has left the list.
export default class extends Controller {
  hold() {
    this.element.style.minBlockSize = `${this.element.getBoundingClientRect().height}px`
  }

  keep(event) {
    const { target, detail: { attributeName } } = event
    if (target === this.element && attributeName === "style" && target.parentElement.contains(document.activeElement)) event.preventDefault()
  }
}
