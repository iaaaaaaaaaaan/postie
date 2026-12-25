const SOON = 1000
const NEAR = 24

let press

// One with the keyboard has no place.
addEventListener("click", (event) => { press = event.detail ? event : null }, true)

// Somebody who presses again at the same place within a second means what they pressed first, and not what is there since: what
// was under a menu or below a row, or the next page.
export function swallowSecondPress() {
  if (!press) return

  const { clientX, clientY } = press
  const swallow = (event) => {
    if (!event.detail || Math.hypot(event.clientX - clientX, event.clientY - clientY) > NEAR) return

    event.preventDefault()
    event.stopPropagation()
  }

  addEventListener("click", swallow, true)
  setTimeout(() => removeEventListener("click", swallow, true), SOON)
}
