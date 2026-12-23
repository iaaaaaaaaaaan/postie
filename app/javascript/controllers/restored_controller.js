import { Controller } from "@hotwired/stimulus"

// Back can bring a page as it was, without a question to postie. Turbo may have changed what the page shows since it loaded,
// so a header of that page cannot say whether it may. What depends on who is signed in asks again then.
export default class extends Controller {
  ask({ persisted }) {
    if (persisted) location.reload()
  }
}
