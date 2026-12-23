(() => {
  const FONT_SIZES = [ 12, 13, 14, 16, 20, 24 ]
  const CONTROLS = "input:not([type=hidden]), select, textarea"
  const TARGETS = `a[href], button, summary, [tabindex="0"], ${CONTROLS}`
  const TOUCH_TARGETS = `button, summary, .button, nav a[href], ${CONTROLS}`
  const READING = `td, dt, dd, pre, label, a, button, summary, .field-hint, .field-error, .filter-token, ${CONTROLS}`
  const READING_MINIMUM = 13
  const LINES_APART = 8
  const TOLERANCE = 0.01

  const failures = []
  const fail = (element, problem) => failures.push(`${describe(element)} ${problem}`)

  const describe = element => {
    const name = element.getAttribute("aria-label") || element.textContent.trim().replace(/\s+/g, " ")
    return `<${element.localName} class="${element.getAttribute("class") ?? ""}"> "${name.slice(0, 40)}"`
  }

  const visible = selector => [ ...document.body.querySelectorAll(selector) ].filter(element => element.checkVisibility())
  const hasText = element => [ ...element.childNodes ].some(node => node.nodeType === Node.TEXT_NODE && node.data.trim())
  const style = element => getComputedStyle(element)

  const texts = visible("*").filter(element => hasText(element) || element.matches(CONTROLS))
  for (const element of texts) {
    const size = parseFloat(style(element).fontSize)
    if (!FONT_SIZES.includes(size)) fail(element, `has ${size}px text`)
    if (size < READING_MINIMUM && element.closest(READING) && !element.closest(".badge")) fail(element, `has ${size}px text to read`)
  }

  const controls = visible(CONTROLS)
  if (matchMedia("(width <= 640px)").matches) {
    for (const element of [ ...controls, ...visible("[contenteditable]") ]) {
      const size = parseFloat(style(element).fontSize)
      if (size < 16) fail(element, `has ${size}px text in a control on a narrow screen`)
    }
  }

  const targets = visible(TARGETS)
  const coarse = matchMedia("(pointer: coarse)").matches
  for (const element of targets) {
    const { width, height } = element.getBoundingClientRect()
    if (Math.min(width, height) < 24 - TOLERANCE) fail(element, `is a ${width}x${height}px target`)
    if (coarse && element.matches(TOUCH_TARGETS) && height < 44 - TOLERANCE) fail(element, `is ${height}px high for touch`)
  }

  // Two borders that run beside each other are never near. This leaves out what floats or scrolls over the page, the rows of a
  // table or of facts, which are dense, and the sides of a pill in a message, where a space is part of the message.
  const nearest = (element, test) => element && !test(element) ? nearest(element.parentElement, test) : element
  const floats = element => [ "absolute", "fixed", "sticky" ].includes(style(element).position)
  const scrolls = element => element.scrollHeight > element.clientHeight && [ "auto", "scroll" ].includes(style(element).overflowY)
  const inText = element => style(element).display.startsWith("inline") && style(element.parentElement).whiteSpace === "pre-wrap"

  const lines = visible("*").flatMap(element => {
    const css = style(element)
    const sides = [ "Top", "Bottom", ...(inText(element) ? [] : [ "Left", "Right" ]) ]
    const drawn = sides.filter(side => parseFloat(css[`border${side}Width`]) && css[`border${side}Color`] !== "rgba(0, 0, 0, 0)")
    if (!drawn.length) return []

    const box = element.getBoundingClientRect()
    const layer = nearest(element, floats)
    const region = nearest(element.parentElement, parent => parent.matches("td, th, dd") || scrolls(parent))
    return drawn.map(side => {
      const level = [ "Top", "Bottom" ].includes(side)
      return { element, layer, region, level, at: box[side.toLowerCase()], from: level ? box.left : box.top, to: level ? box.right : box.bottom }
    })
  })

  const near = lines.flatMap((a, i) => lines.slice(i + 1).flatMap(b => {
    const apart = Math.round(Math.abs(a.at - b.at) * 10) / 10
    const beside = a.level === b.level && Math.min(a.to, b.to) - Math.max(a.from, b.from) > TOLERANCE
    if (apart >= LINES_APART || !beside || a.element === b.element || a.layer !== b.layer || a.region !== b.region) return []
    return `${describe(a.element)} has a line ${apart}px from one of ${describe(b.element)}, nearer than the ${LINES_APART}px of --gap-item`
  }))
  failures.push(...new Set(near))

  const root = document.documentElement
  if (root.scrollWidth > root.clientWidth) {
    failures.push(`page scrolls horizontally, ${root.scrollWidth}px in ${root.clientWidth}px`)
    const outside = visible("*").filter(element => element.getBoundingClientRect().right > root.clientWidth + TOLERANCE && !element.closest("[tabindex='0']"))
    for (const element of outside) fail(element, "is wider than the page")
  }

  const scrollable = visible("*").filter(element => element.scrollWidth > element.clientWidth && [ "auto", "scroll" ].includes(style(element).overflowX))
  for (const element of scrollable) {
    if (element.tabIndex < 0) fail(element, "scrolls but cannot take focus")
  }

  for (const element of visible("[style]")) fail(element, "has an inline style")

  return {
    failures,
    checked: {
      texts: texts.length,
      controls: controls.length,
      targets: targets.length,
      lines: lines.length,
      ...(matchMedia("(width: 320px)").matches && { "scroll regions": scrollable.length })
    }
  }
})()
