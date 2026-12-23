import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "source", "status" ]

  async copy() {
    if (navigator.clipboard) {
      await navigator.clipboard.writeText(this.sourceTarget.textContent)
    } else {
      getSelection().selectAllChildren(this.sourceTarget)
      document.execCommand("copy")
    }

    this.statusTarget.textContent = "Copied"
    setTimeout(() => this.clear(), 2000)
  }

  // "Copied" stays when the page reads itself again.
  keep(event) {
    event.preventDefault()
  }

  clear() {
    this.statusTarget.textContent = ""
  }
}
