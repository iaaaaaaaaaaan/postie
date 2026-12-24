const DOUBLE_CLICK = 500

function swallow(event) {
  if (event.detail < 2) return

  event.preventDefault()
  event.stopPropagation()
}

// The second press of a double click falls on what was under a menu or below a row, or on the next page. Nobody meant that.
export function swallowSecondPress() {
  addEventListener("click", swallow, true)
  setTimeout(() => removeEventListener("click", swallow, true), DOUBLE_CLICK)
}
