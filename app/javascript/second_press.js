const DOUBLE_CLICK = 500
const ANSWER = 3000
const NEAR = 24
const GLANCE = 1000

let last

// Where a press leads, which stays the same when the page draws its button again.
function deed(element) {
  const { form, href } = element.closest("a, button") ?? {}
  return form ? `${form.elements._method?.value} ${form.getAttribute("action")}` : href
}

// One with the keyboard has no place.
addEventListener("click", ({ target, detail, clientX: x, clientY: y, timeStamp: at }) => {
  last = detail ? { deed: deed(target), x, y, at } : null
}, true)

// Until the time is over, or whoever called this ends it. Whoever scrolls or types chooses from what is there now. The browser
// cancels the pointer of a finger that begins to scroll.
function swallow(unmeant, milliseconds) {
  const over = new AbortController()

  addEventListener("click", (event) => {
    if (!unmeant(event)) return

    event.preventDefault()
    event.stopPropagation()
  }, { capture: true, signal: over.signal })
  for (const name of [ "wheel", "pointercancel", "input" ]) addEventListener(name, () => over.abort(), { capture: true, passive: true, signal: over.signal })
  setTimeout(() => over.abort(), milliseconds)

  return over
}

// The second press of a double click falls on what was under a menu, or on the next page. Nobody meant that.
export function swallowSecondPress() {
  swallow((event) => event.detail > 1, DOUBLE_CLICK)
}

// Somebody who presses again at the same place means what they pressed first, and not another button that came there by itself.
// Safari also takes a finger beside a button that is off for one on the next button. Whoever pointed elsewhere in between chose
// what is there now, and so did whoever presses the same button again, unless that is a double click.
export function swallowPressesHere() {
  if (!last) return

  const { deed: first, x, y, at } = last
  const here = ({ clientX, clientY }) => Math.hypot(clientX - x, clientY - y) <= NEAR
  const over = swallow((event) => {
    const { target, detail, timeStamp } = event
    return detail && here(event) && !target.closest("dialog") && (timeStamp - at < DOUBLE_CLICK || deed(target) !== first)
  }, ANSWER)

  for (const name of [ "pointermove", "pointerdown" ]) addEventListener(name, (event) => here(event) || over.abort(), { capture: true, passive: true, signal: over.signal })
}

// What a press at each place of the window leads to.
function pressesNow() {
  return [ ...document.querySelectorAll("a[href], button") ].map((element) => ({ box: element.getBoundingClientRect(), deed: deed(element) }))
}

// A page that reads itself again can bring another button to the place of the one that a person is about to press, such as an
// Undo whose time is over. Until they had time to see that, or pressed something else, a press is for what was there before.
export function swallowPressesOnWhatComes() {
  const came = new AbortController()
  const guard = () => {
    came.abort()

    const before = pressesNow()
    const over = swallow(({ target, detail, clientX: x, clientY: y }) => {
      const was = detail && before.find(({ box }) => x >= box.left && x <= box.right && y >= box.top && y <= box.bottom)
      if (was && deed(target) !== was.deed) return true

      over.abort()
    }, GLANCE)
  }

  for (const name of [ "turbo:before-render", "turbo:before-frame-render" ]) addEventListener(name, guard, { signal: came.signal })
}
