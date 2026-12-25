const DOUBLE_CLICK = 500
const ANSWER = 3000
const NEAR = 24

let press

// One with the keyboard has no place.
addEventListener("click", (event) => { press = event.detail ? event : null }, true)

function swallow(unmeant, milliseconds) {
  const stop = (event) => {
    if (!unmeant(event)) return

    event.preventDefault()
    event.stopPropagation()
  }

  addEventListener("click", stop, true)
  setTimeout(() => removeEventListener("click", stop, true), milliseconds)
}

// The second press of a double click falls on what was under a menu, or on the next page. Nobody meant that.
export function swallowSecondPress() {
  swallow((event) => event.detail > 1, DOUBLE_CLICK)
}

// Somebody who presses again at the same place before they can have read the answer means what they pressed first, and not the
// button that is there since. A finger makes no double click, and Safari takes one beside a button that is off for the next one.
export function swallowPressesHere() {
  if (!press) return

  const { clientX, clientY } = press
  swallow((event) => event.detail && Math.hypot(event.clientX - clientX, event.clientY - clientY) <= NEAR, ANSWER)
}
