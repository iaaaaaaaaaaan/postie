import { Controller } from "@hotwired/stimulus"

// Shows the items of a list that have these words.
export default class extends Controller {
  static targets = [ "item", "words", "none" ]

  filter() {
    const words = this.wordsTarget.value.toLowerCase()
    for (const item of this.itemTargets) item.hidden = !item.dataset.searchWords.toLowerCase().includes(words)
    this.noneTarget.hidden = this.itemTargets.some((item) => !item.hidden)
  }

  pickFirst() {
    this.itemTargets.find((item) => !item.hidden)?.click()
  }

  clear() {
    this.wordsTarget.value = ""
    this.filter()
  }
}
