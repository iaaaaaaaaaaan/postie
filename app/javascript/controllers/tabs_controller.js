import { Controller } from "@hotwired/stimulus"

// The arrow keys, Home and End move between the tabs too, and choose the one that they reach.
export default class extends Controller {
  static targets = [ "tab" ]

  choose({ target }) {
    const chosen = target.closest("[role=tab]")
    if (chosen) this.show(chosen)
  }

  // For a button elsewhere that names the tab where its result shows.
  follow({ detail: { formSubmission: { submitter } } }) {
    const tab = this.tabTargets.find(({ id }) => id === submitter?.dataset.showsTab)
    if (tab) this.show(tab)
  }

  move(event) {
    const at = this.tabTargets.indexOf(event.target)
    const to = { ArrowLeft: at - 1, ArrowRight: at + 1, Home: 0, End: -1 }[event.key]
    if (to === undefined) return

    event.preventDefault()
    const tab = this.tabTargets.at(to % this.tabTargets.length)
    tab.focus()
    this.show(tab)
  }

  show(chosen) {
    for (const tab of this.tabTargets) {
      tab.ariaSelected = String(tab === chosen)
      tab.tabIndex = tab === chosen ? 0 : -1
    }
  }
}
