import { Controller } from "@hotwired/stimulus"

// The notice of a deletion stands in for the row, for a person who cannot see the Undo there. Whoever can see and press that one
// gets no second one, and the notice is only for a screen reader. This is settled once, as the page arrives and before it is
// painted, so nothing moves.
export default class extends Controller {
  // The notice takes room above the row, so it goes first.
  settle() {
    const { form } = this.element.querySelector("button")
    const own = document.querySelector(`.going [action="${form.getAttribute("action")}"] button`)

    this.element.classList.add("visually-hidden")
    if (own && inSight(own)) form.remove()
    else this.element.classList.remove("visually-hidden")
  }
}

// From its top to its bottom, with nothing over it, such as the bar of a phone.
function inSight(button) {
  const { left, top, width, height } = button.getBoundingClientRect()
  return [ top + 1, top + height - 1 ].every((y) => button.contains(document.elementFromPoint(left + width / 2, y)))
}
