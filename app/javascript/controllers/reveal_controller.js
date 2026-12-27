import { Controller } from "@hotwired/stimulus"

// What a person adds can come below the edge of what they see. An open menu stays at its button instead, for the next
// press in it.
export default class extends Controller {
  connect() {
    if (!document.querySelector(":popover-open")) this.element.scrollIntoView({ block: "nearest" })
  }
}
