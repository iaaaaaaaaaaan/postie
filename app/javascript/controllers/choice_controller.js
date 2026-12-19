import { Controller } from "@hotwired/stimulus"

// Ticks every line at once, and says how many are ticked.
export default class extends Controller {
  static targets = [ "all", "box", "words", "elsewhere" ]

  connect() {
    this.allTarget.hidden = false
    this.count()
  }

  // Older lines came in below.
  boxTargetConnected() {
    this.count()
  }

  toggle({ target }) {
    for (const box of this.boxTargets) box.checked = target.checked
    this.count()
  }

  count() {
    const chosen = this.boxTargets.filter((box) => box.checked).length
    const elsewhere = this.elsewhereTargets.length
    const all = this.allTarget.querySelector("input")

    all.checked = chosen === this.boxTargets.length
    all.indeterminate = chosen > 0 && !all.checked
    this.instructions ??= this.wordsTarget.textContent
    this.wordsTarget.textContent = chosen + elsewhere ? this.words(chosen, elsewhere) : this.instructions
  }

  words(chosen, elsewhere) {
    return `${chosen} of ${this.boxTargets.length} chosen${elsewhere ? `, and ${elsewhere} on newer pages` : ""}`
  }
}
