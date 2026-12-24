import { Controller } from "@hotwired/stimulus"
import { swallowSecondPress } from "second_press"

// A press can leave less in a row, such as no button. The row keeps its height then, so that the next press, at the same place
// or in another row, is where the person sees it. It lets go when the page reads itself again and the person has gone on to
// something outside the list. A button that is off while its answer is on the way has no focus, and neither has the list then.
export default class extends Controller {
  hold() {
    this.element.style.minBlockSize = `${this.element.getBoundingClientRect().height}px`
  }

  // It can also end the row, and then what is below comes under the pointer.
  press() {
    this.hold()
    swallowSecondPress()
  }

  keep(event) {
    const { target, detail: { attributeName } } = event
    if (target === this.element && attributeName === "style" && !this.left) event.preventDefault()
  }

  get left() {
    const { activeElement, body } = document
    return activeElement !== body && !this.element.parentElement.contains(activeElement)
  }
}
