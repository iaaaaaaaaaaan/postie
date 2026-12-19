import { Controller } from "@hotwired/stimulus"

// A link to the page that a person may have come from. Then it goes back there, where the page stands as they left it,
// with its filters, which the link loses when this page loads again. A new visit starts at the top. A browser that does
// not tell where a person came from follows the link.
export default class extends Controller {
  follow(event) {
    const { navigation } = window
    const previous = navigation?.entries()[navigation.currentEntry.index - 1]
    if (!previous?.url || new URL(previous.url).pathname !== event.target.pathname) return

    event.preventDefault()
    event.detail.originalEvent.preventDefault()
    history.back()
  }
}
