import { Controller } from "@hotwired/stimulus"

// The setup of a destination: a field that belongs to one choice of another shows with that choice. A
// disabled fieldset is hidden, and the form neither asks for its field nor sends it.
export default class extends Controller {
  static targets = [ "choice", "only" ]

  connect() {
    this.choose()
  }

  choose() {
    for (const only of this.onlyTargets) {
      only.disabled = Object.entries(JSON.parse(only.dataset.setupOnly)).some(([ name, value ]) => this.element.elements[name].value !== value)
    }
  }
}
