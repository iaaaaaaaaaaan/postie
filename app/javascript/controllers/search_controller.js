import { Controller } from "@hotwired/stimulus"

// Shows the items of a list that have these words. The others keep their room, or the menu would move with each letter.
export default class extends Controller {
  static targets = [ "item", "words", "none" ]

  filter() {
    const words = this.wordsTarget.value.toLowerCase()
    for (const item of this.itemTargets) {
      item.classList.toggle("is-left-out", !item.dataset.searchWords.toLowerCase().includes(words))
    }
    this.noneTarget.hidden = Boolean(this.firstItem)
  }

  pickFirst() {
    this.firstItem?.click()
  }

  clear() {
    this.wordsTarget.value = ""
    this.filter()
  }

  get firstItem() {
    return this.itemTargets.find((item) => !item.classList.contains("is-left-out"))
  }
}
