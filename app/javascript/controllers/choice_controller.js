import { Controller } from "@hotwired/stimulus"

// Ticks every line at once, and says how many are ticked.
export default class extends Controller {
  static targets = [ "all", "box", "words", "elsewhere", "next" ]
  static values = { most: Number, instructions: String }

  // For each line that the page starts with, and for each older one that comes in below.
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
    this.instructionsValue ||= this.wordsTarget.textContent
    this.wordsTarget.textContent = chosen + elsewhere ? this.words(chosen, elsewhere) : this.instructionsValue
    for (const button of this.nextTargets) button.disabled = chosen + elsewhere > this.mostValue
  }

  words(chosen, elsewhere) {
    if (chosen + elsewhere > this.mostValue) {
      return `${chosen + elsewhere} chosen, and at most ${this.mostValue} can be ticked. Filter the wire, then take all of them.`
    }
    return `${chosen} of ${this.boxTargets.length} chosen${elsewhere ? `, and ${elsewhere} on newer pages` : ""}`
  }
}
