(() => {
  // Title, what tells its thing apart, title of an empty page, section, words, button, strong words, code, state, tag or small title.
  const TEXT_STYLES = [ "24px 600 sans", "16px 400 mono", "20px 600 sans", "16px 600 sans", "14px 400 sans", "14px 500 sans", "14px 600 sans", "13px 400 mono", "12px 500 sans" ]
  const TOUCH_FIELD_STYLES = [ "16px 400 sans", "16px 400 mono" ]
  const CONTROLS = "input:not([type=hidden]), select, textarea"
  const TOGGLES = "[type=checkbox], [type=radio]"
  const TARGETS = `a[href], button, summary, [tabindex="0"], ${CONTROLS}`
  const TOUCH_TARGETS = `button, summary, .button, nav a[href], ${CONTROLS}`
  const READING = `td, dt, dd, pre, label, a, button, summary, .field-hint, .field-error, ${CONTROLS}`
  const READING_MINIMUM = 13
  const FIELD_HEIGHTS = { mouse: [ 28, 36 ], touch: [ 44 ] }
  const LINES_APART = 8
  const WAY_BACK = 28
  const GRID = 4
  const INSETS = [ 2, 4, 8, 12, 16 ]
  const BESIDE = 16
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
  const touch = matchMedia("(width <= 640px), (pointer: coarse)").matches
  for (const element of texts) {
    const { fontSize, fontWeight, fontFamily } = style(element), size = parseFloat(fontSize)
    const look = `${fontSize} ${fontWeight} ${fontFamily.includes("mono") ? "mono" : "sans"}`
    const field = touch && element.closest(`${CONTROLS}, [contenteditable]`)
    if (!TEXT_STYLES.includes(look) && !(field && TOUCH_FIELD_STYLES.includes(look))) fail(element, `has text in ${look}, and the styles of text are ${TEXT_STYLES.join(", ")}`)
    if (size < READING_MINIMUM && element.closest(READING) && !element.closest(".badge, .tag")) fail(element, `has ${size}px text to read`)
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

  const bordered = visible("*").map(element => {
    const css = style(element)
    const sides = [ "Top", "Right", "Bottom", "Left" ].filter(side => parseFloat(css[`border${side}Width`]) && css[`border${side}Color`] !== "rgba(0, 0, 0, 0)")
    return { element, css, sides, box: element.getBoundingClientRect() }
  }).filter(({ sides }) => sides.length)

  const lines = bordered.flatMap(({ element, sides, box }) => {
    const layer = nearest(element, floats)
    const region = nearest(element.parentElement, parent => parent.matches("td, th, dd") || scrolls(parent))
    return sides.filter(side => !inText(element) || [ "Top", "Bottom" ].includes(side)).map(side => {
      const level = [ "Top", "Bottom" ].includes(side)
      return { element, layer, region, level, at: box[side.toLowerCase()], from: level ? box.left : box.top, to: level ? box.right : box.bottom }
    })
  })

  const crowded = lines.flatMap((a, i) => lines.slice(i + 1).flatMap(b => {
    const apart = Math.round(Math.abs(a.at - b.at) * 10) / 10
    const beside = a.level === b.level && Math.min(a.to, b.to) - Math.max(a.from, b.from) > TOLERANCE
    if (apart >= LINES_APART || !beside || a.element === b.element || a.layer !== b.layer || a.region !== b.region) return []
    return `${describe(a.element)} has a line ${apart}px from one of ${describe(b.element)}, nearer than the ${LINES_APART}px of --gap-item`
  }))
  failures.push(...new Set(crowded))

  // A box holds other things. This leaves out what a person presses or fills in. What floats, and an opened row of a table,
  // begins anew.
  const PRESSED = `button, .button, a[href], .input, .chip, ${CONTROLS}`
  const boxes = new Set(bordered.filter(({ element, sides }) => sides.length === 4 && !element.closest(PRESSED)).map(({ element }) => element))
  const holder = (element, stops = () => false) => nearest(element.parentElement, parent => boxes.has(parent) || floats(parent) || stops(parent))
  const depth = element => element ? Number(boxes.has(element)) + (floats(element) ? 0 : depth(holder(element))) : 0
  for (const element of boxes) {
    if (depth(element) > 2) fail(element, `is the third box in one another, inside ${describe(holder(element))}, so set it apart with a gap or a line`)
  }

  const canScroll = element => [ "overflowX", "overflowY" ].some(axis => [ "auto", "scroll" ].includes(style(element)[axis]))
  for (const element of targets) {
    const box = holder(element, canScroll)
    if (!boxes.has(box) || canScroll(box)) continue
    const inner = element.getBoundingClientRect(), outer = box.getBoundingClientRect()
    const outside = Math.max(outer.left - inner.left, inner.right - outer.right, outer.top - inner.top, inner.bottom - outer.bottom)
    if (outside > 0.5) fail(element, `stands ${Math.round(outside)}px outside its box, ${describe(box)}`)
  }

  // A shadow lifts what floats over the page, such as a menu or a dialog. A ring or a line has neither an offset nor a blur.
  const lifts = shadow => !shadow.includes("inset") && (shadow.match(/-?[\d.]+px/g) ?? []).slice(0, 3).some(length => parseFloat(length))
  for (const element of visible("*")) {
    if (style(element).boxShadow.split(/,(?![^(]*\))/).some(lifts) && !floats(element)) fail(element, "has a shadow, and does not float over the page")
  }

  // A person tells by its look what a button is for. The gallery shows the looks side by side, so there only the shape counts.
  const placed = element => ({ element, box: element.getBoundingClientRect(), region: nearest(element, parent => floats(parent) || scrolls(parent)) })
  const buttons = visible(".button").map(element => ({ ...placed(element), size: style(element).minBlockSize }))
  const used = selector => buttons.filter(({ element }) => element.matches(selector) && !element.closest(".gallery-section"))
  const between = (a, b) => ({ across: Math.max(a.left, b.left) - Math.min(a.right, b.right), down: Math.max(a.top, b.top) - Math.min(a.bottom, b.bottom) })
  const near = (a, b) => a !== b && a.region === b.region && Object.values(between(a.box, b.box)).every(gap => gap <= BESIDE)

  buttons.forEach((a, i) => {
    const uneven = buttons.slice(i + 1).find(b => near(a, b) && between(a.box, b.box).down < 0 && a.size !== b.size)
    if (uneven) fail(a.element, `is a button of ${a.size} beside one of ${uneven.size}, ${describe(uneven.element)}, so give both one size`)
  })
  for (const { element, box } of buttons.filter(({ element }) => element.matches(".button-icon"))) {
    if (Math.abs(box.width - box.height) > 0.5) fail(element, `is an icon button of ${box.width}x${box.height}px, and not square, so leave its padding to the component`)
    if (!(element.getAttribute("aria-label") ?? element.textContent).trim()) fail(element, "is an icon button without a name")
  }
  for (const { element } of used(".button-danger:not(dialog *)")) fail(element, "is red outside a dialog, so make it a ghost that opens one")
  for (const { element } of used(".button-primary:not(:disabled, dialog *)").slice(1)) fail(element, "is one more filled button on the screen, so make it secondary")
  for (const button of used(".button-ghost:not(.button-icon)")) {
    if (!buttons.some(other => near(button, other))) fail(button.element, "is a ghost button alone, so make it secondary")
  }

  // A field is one of a family, in a form, over the wire and in the editor, whichever browser draws it. A message is one field
  // with its text and its pills, and a chip is none. Of a checkbox or a switch a person sees its ::before.
  const paint = document.createElement("canvas").getContext("2d")
  const hex = color => Object.assign(paint, { fillStyle: color }).fillStyle
  const token = name => hex(style(document.documentElement).getPropertyValue(name))
  const fieldOf = element => element.parentElement.matches(".input") ? element.parentElement : element
  const typed = [ ...controls, ...visible("[contenteditable]") ].filter(element => !element.closest(".chip"))
  const lookOf = element => element.matches(TOGGLES) ? getComputedStyle(element, "::before") : style(element)
  const heights = FIELD_HEIGHTS[coarse ? "touch" : "mouse"]

  const oneLine = []
  for (const element of new Set(typed.map(fieldOf))) {
    if (style(element).appearance !== "none") {
      fail(element, "is a field that the browser draws, so make it with the form builder, or in the editor with textField or selectField")
      continue
    }

    if (element.matches("select") && !element.parentElement.querySelector(":scope > .icon")) fail(element, "is a select without its arrow")

    const look = lookOf(element), toggle = element.matches(TOGGLES)
    if (!toggle && look.borderTopLeftRadius !== "8px") fail(element, `is a field with corners of ${look.borderTopLeftRadius}, and not of --radius-md`)
    if (!toggle && element.matches("input, select")) {
      const field = placed(element), { height } = field.box
      oneLine.push(field)
      if (!heights.some(right => Math.abs(height - right) <= 0.5)) fail(element, `is a field ${height}px high, and a field is ${heights.join(" or ")}px`)
    }

    const off = element.matches(":disabled"), wrong = !off && element.matches("[aria-invalid=true], :has(> [aria-invalid=true])")
    const line = off ? "--color-border" : wrong ? "--color-danger-border" : "--color-border-control"
    if (look.borderTopWidth !== "1px" || hex(look.borderTopColor) !== token(line)) fail(element, `is a field with a line of ${look.borderTopWidth} in ${hex(look.borderTopColor)}, and not of 1px in ${line}`)
    if (wrong && !look.boxShadow.endsWith("0px 0px 0px 1px inset")) fail(element, "is a wrong field without a line of double width, so only a color says it")

    const fixed = off || element.matches("[readonly]"), sunken = hex(look.backgroundColor) === token("--color-sunken")
    if (fixed && !sunken) fail(element, "is a field that nobody can fill in, and does not look it")
    if (!fixed && sunken) fail(element, "is a field to fill in that looks as if it were off")
  }

  for (const element of typed.filter(element => element.matches(":focus-visible"))) {
    const { outlineStyle, outlineWidth, outlineColor } = lookOf(fieldOf(element))
    if (outlineStyle !== "solid" || parseFloat(outlineWidth) < 2 || hex(outlineColor) !== token("--color-focus")) fail(element, "is a field with the focus and without its ring")
  }

  const neighbors = [ ...buttons, ...oneLine, ...visible(".flow-pill:not(.input > *)").map(placed) ]
  for (const field of oneLine) {
    const inRow = other => near(field, other) && between(field.box, other.box).down < -0.5 * Math.min(field.box.height, other.box.height)
    const uneven = neighbors.find(other => inRow(other) && [ "top", "bottom" ].some(side => Math.abs(field.box[side] - other.box[side]) > 0.5))
    if (uneven) fail(field.element, `is a field ${field.box.height}px high that does not line up with ${describe(uneven.element)} beside it, which is ${uneven.box.height}px high`)
  }

  // Color is for what needs a person. What is painted in one is broken, waits for somebody or for another try, or is an alert.
  // This leaves out what a person presses or fills in, with all that is in it, and a message as its chat shows it.
  const PAINTED = ".badge-loud, .badge-soft, .alert, .shell-alarm"
  const OWN_COLORS = `button, .button, .input, .output-message, ${CONTROLS}`
  const paints = new Set([ "info", "success", "warning", "danger" ].flatMap(tone => [ `--color-${tone}-bg`, `--color-${tone}-border` ]).concat("--color-danger-solid").map(token))
  const grounds = visible("*").map(element => [ element, style(element).backgroundColor ])
  const edges = bordered.flatMap(({ element, css, sides }) => sides.map(side => [ element, css[`border${side}Color`] ]))
  const painted = new Set([ ...grounds, ...edges ].filter(([ , color ]) => paints.has(hex(color))).map(([ element ]) => element))
  for (const element of painted) {
    if (!element.matches(PAINTED) && !element.closest(OWN_COLORS)) fail(element, "is painted in a color, and is not broken, waiting or an alert, so give the color to its icon alone")
  }

  // A template that prints a value where it has no words shows a bare "false". What a webhook had, such as true, is in the font
  // of code, on a pill or in a message.
  const BARE = /^(false|true|nil|null|undefined|NaN|\[object Object\])$/
  for (const element of texts.filter(element => !style(element).fontFamily.includes("mono") && !element.closest(OWN_COLORS))) {
    const bare = [ ...element.childNodes ].find(node => node.nodeType === Node.TEXT_NODE && BARE.test(node.data.trim()))
    if (bare) fail(element, `shows the bare word ${bare.data.trim()}, which is a value and no text for a person`)
  }

  // A state has no outline, or it looks like a button. This also finds one that a page draws by hand.
  const STATE = /^(Failed|Failing|Retrying|Paused|Queued|Waiting|Delivered|Skipped|Not needed|Healthy|Quiet)( · .+)?$/
  const ownText = element => [ ...element.childNodes ].filter(node => node.nodeType === Node.TEXT_NODE).map(node => node.data).join("").trim()
  const states = [ ...visible(".badge, .mark"), ...texts.filter(element => STATE.test(ownText(element)) && !element.closest(".badge")) ]
  const outlines = new Set(bordered.filter(({ sides, box }) => sides.length === 4 && box.height < 48).map(({ element }) => element))
  for (const element of states) {
    const { boxShadow, outlineStyle } = style(element), around = [ element, element.parentElement, element.parentElement.parentElement ]
    if (around.some(one => outlines.has(one)) || boxShadow !== "none" || outlineStyle !== "none") fail(element, "is a state with an outline, so make it with ui_status, or in the editor with badge")
  }

  const BROKEN = /^(Failed|Failing|Fails|Cannot read it)( · .+)?$/
  for (const element of states.filter(element => element.matches(".badge.tone-danger") || BROKEN.test(ownText(element)))) {
    const ground = hex(style(element).backgroundColor)
    if (ground !== token("--color-danger-solid")) fail(element, `is broken and stands on ${ground}, and not on --color-danger-solid`)
  }

  // A row says what it is, then how it is, and at its end what a person can do. A state has no room beside a name of several
  // lines, or beside one that is nearly as wide as the row, and starts the next line then.
  const narrow = matchMedia("(width < 768px)").matches
  const wordsBox = element => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT), range = document.createRange(), boxes = []
    while (walker.nextNode()) {
      range.selectNodeContents(walker.currentNode)
      boxes.push(...range.getClientRects())
    }
    const [ left, top, right, bottom ] = [ "left", "top", "right", "bottom" ].map((side, i) => Math[i < 2 ? "min" : "max"](...boxes.map(box => box[side])))
    return { left, top, right, bottom, lines: new Set(boxes.map(box => Math.round(box.top))).size }
  }
  const middle = ({ top, bottom }) => (top + bottom) / 2

  // The words of a button stay on one line for as long as the box or the page around it has room for them.
  for (const { element, box } of used(":not(.button-icon)").filter(({ element }) => wordsBox(element).lines > 1)) {
    const around = holder(element) ?? document.querySelector("main"), { paddingLeft, paddingRight } = style(around)
    const label = element.lastElementChild ?? element, { fontWeight, fontSize, fontFamily } = style(label)
    paint.font = `${fontWeight} ${fontSize} ${fontFamily}`
    const width = paint.measureText(label.textContent.trim()).width + box.width - label.getBoundingClientRect().width
    if (width <= around.clientWidth - parseFloat(paddingLeft) - parseFloat(paddingRight)) fail(element, `breaks its words into lines of ${Math.round(box.width)}px, and has room for all of its ${Math.round(width)}px, so give the button that room`)
  }

  // The title of a page stands at one place, whatever is beside or below it, and lower by one line where the way back is above
  // it. The pages that are not listed here have a title of another kind so far: a scene stands in the middle.
  const main = document.querySelector(".shell-main")
  for (const element of visible(".shell-main h1.page-title:not(.beacon *, .empty-state *)")) {
    const { left, top } = main.getBoundingClientRect(), { paddingLeft, paddingTop } = style(main)
    const header = element.closest(".page-header"), back = header.querySelector(".link-back")
    const line = (back ? element : header).getBoundingClientRect(), edge = left + parseFloat(paddingLeft), start = top + parseFloat(paddingTop) + (back ? WAY_BACK : 0)
    if (Math.abs(element.getBoundingClientRect().left - edge) > 0.5) fail(element, `is a title that starts ${Math.round(element.getBoundingClientRect().left - edge)}px from the edge that all pages share`)
    if (Math.abs(line.top - start) > 0.5 || line.height < heights.at(-1) - 0.5) fail(element, `is a title in a line ${Math.round(line.height)}px high that starts ${Math.round(line.top - start)}px from the place that all titles have, which is ${heights.at(-1)}px high`)
  }
  const apart = (a, b) => Math.hypot(...Object.values(between(a, b)).map(gap => Math.max(gap, 0)))

  for (const row of visible(".list-item")) {
    const box = row.getBoundingClientRect(), title = wordsBox(row.querySelector(".list-title")), name = wordsBox([ ...row.querySelectorAll(".list-title, .list-subtitle") ].at(-1))
    const actions = buttons.filter(({ element }) => row.contains(element) && !element.closest(".list-details, dialog"))

    for (const element of row.querySelectorAll(".badge")) {
      if (element.closest(".list-details, dialog")) continue

      const state = element.getBoundingClientRect(), after = state.left - name.right, under = between(name, state).down
      const room = element.parentElement.getBoundingClientRect().right - name.right
      const fits = name.lines === 1 && state.width + LINES_APART <= room
      const placed = under < 0 ? Math.abs(after - LINES_APART) <= 0.5 : !fits && under <= LINES_APART && Math.abs(state.left - title.left) <= 0.5
      if (!placed) fail(element, `is a state ${under < 0 ? `${Math.round(after)}px after` : "under"} the name of its row, so give it to ui/list_item, which puts it ${LINES_APART}px after the name`)

      if (under < 0 && name.lines === 1 && Math.abs(middle(state) - middle(name)) > 2) fail(element, "is a state that is not on the line of the name of its row")

      const nearer = actions.find(button => apart(button.box, state) <= Math.min(apart(title, state), apart(name, state)))
      if (nearer) fail(element, `is a state that is nearer to ${describe(nearer.element)} than to the name of its row`)
    }

    if (!actions.length) continue

    const sizes = new Set(actions.map(({ size }) => size))
    const looks = new Set(actions.filter(({ element }) => !element.matches(".button-icon")).map(({ element }) => element.className.match(/button-(primary|secondary|ghost|danger)/)[1]))
    if (sizes.size > 1) fail(row, `is a row with buttons of ${[ ...sizes ].join(" and ")}, so give them one size`)
    if (looks.size > 2) fail(row, `is a row with buttons that look ${[ ...looks ].join(", ")}, so give them two looks at most`)

    // Dots stay beside the name on a phone, and so does one button at the head of a list of events.
    const beside = ".list-actions > .menu:only-child, .list-actions > .dialog-host:only-child > .menu, .list-actions:has(> :only-child):has(+ .list-details > .lines)"
    const under = narrow && !row.querySelector(beside)
    if (!under && title.lines === 1 && Math.abs(middle(actions[0].box) - middle(title)) > 2) fail(row, "is a row with buttons that are not on the line of its name")
    // Nobody sees the box around an icon alone.
    const right = ({ element, box }) => element.matches(".button-icon") ? element.querySelector("path").getBoundingClientRect().right : box.right
    const off = under ? Math.min(...actions.map(({ box }) => box.left)) - box.left : box.right - Math.max(...actions.map(right))
    if (Math.abs(off) > 1) fail(row, `is a row with buttons that ${under ? "start" : "end"} ${Math.round(off)}px from where it ${under ? "starts" : "ends"}`)
  }

  // In a flow a state is about the step whose box it stands in. Between two steps, nobody can tell whose it is.
  for (const element of visible(".flow :is(.badge, .mark, .tag, .field-error):not(.editor-history *)")) {
    if (!holder(element)?.closest(".flow")) fail(element, "is a state between the steps of a flow, so put it into the step that it is about")
  }

  // A border of 1px is a part of the padding beside it. What cuts or scrolls its content can have the height of the window.
  const offGrid = length => Math.abs(length - GRID * Math.round(length / GRID)) > 0.1
  for (const { element, css, sides, box } of bordered) {
    for (const [ padding, beside ] of Map.groupBy(sides.filter(side => css[`border${side}Width`] === "1px"), side => parseFloat(css[`padding${side}`]))) {
      if (!padding || padding % 2) continue
      const inset = INSETS.findLast(size => size <= padding && (padding - size) % GRID === 0)
      const rest = padding === inset ? "" : ` and ${padding - inset}px more`
      fail(element, `has a padding of ${padding}px beside its border at the ${beside.join(" and ").toLowerCase()}, use --inset-${inset}${rest}`)
    }
    const closed = sides.includes("Top") && sides.includes("Bottom") && sides.length > 2
    if (closed && css.overflowY === "visible" && offGrid(box.height)) fail(element, `is ${box.height}px high, not a multiple of ${GRID}px`)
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

  // Only what keeps a row under the pointer of a person sets one, see live_controller.js and steady_controller.js, and what
  // measures where the list of events in the editor ends, see editor/input.js.
  const HOLDS = { ":is(.list-item, .change):is([data-controller~=steady], [data-live-target~=row])": [ "min-block-size" ], "[data-controller~=live]": [ "min-block-size", "margin-block-start" ], ".editor-input": [ "--events" ] }
  for (const element of visible("[style]")) {
    const holds = Object.entries(HOLDS).flatMap(([ selector, names ]) => element.matches(selector) ? names : [])
    const names = [...element.style].filter(name => !holds.includes(name))
    if (names.length) fail(element, `has an inline style of ${names.join(", ")}`)
  }

  return {
    failures,
    checked: {
      texts: texts.length,
      controls: controls.length,
      targets: targets.length,
      lines: lines.length,
      buttons: buttons.length,
      ...(matchMedia("(width: 320px)").matches && { "scroll regions": scrollable.length })
    }
  }
})()
