(() => {
  const FONT_SIZES = [ 12, 13, 14, 16, 20, 24 ]
  const CONTROLS = "input:not([type=hidden]), select, textarea"
  const TARGETS = `a[href], button, summary, [tabindex="0"], ${CONTROLS}`
  const TOUCH_TARGETS = `button, summary, .button, nav a[href], ${CONTROLS}`
  const READING = `td, dt, dd, pre, label, a, button, summary, .field-hint, .field-error, .filter-token, ${CONTROLS}`
  const READING_MINIMUM = 13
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
      ...(matchMedia("(width: 320px)").matches && { "scroll regions": scrollable.length })
    }
  }
})()
