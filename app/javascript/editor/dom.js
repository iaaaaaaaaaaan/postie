// Elements for the transform editor. Webhook content is untrusted, so text only ever goes in as
// textContent or an attribute value, never as markup.
export function h(tag, attributes, ...children) {
  const element = document.createElement(tag)
  for (const [ name, value ] of Object.entries(attributes || {})) {
    if (value == null || value === false) continue
    if (name === "class") element.className = value
    else if (name === "text") element.textContent = value
    else if (name.startsWith("on")) element.addEventListener(name.slice(2), value)
    else element.setAttribute(name, value === true ? "" : value)
  }
  for (const child of children.flat()) if (child != null && child !== false) element.append(child)
  return element
}

// The icons of UiHelper, from a <template> the page renders, so both draw the same paths.
let icons = null
export function useIcons(template) {
  icons = template
}

export function icon(name, label) {
  const svg = icons.content.querySelector(`[data-icon="${name}"] > svg`).cloneNode(true)
  if (label) {
    svg.setAttribute("role", "img")
    svg.setAttribute("aria-label", label)
    svg.removeAttribute("aria-hidden")
  }
  return svg
}

export function button(label, { size = "sm", variant = "secondary", class: extra = "", ...rest } = {}, ...children) {
  return h("button", { type: "button", class: `button button-${variant} button-${size} ${extra}`.trim(), ...rest }, ...(children.length ? children : [ label ]))
}

export function iconButton(name, label, { class: extra = "", ...rest } = {}) {
  return h("button", { type: "button", "aria-label": label, title: label, class: `button button-ghost button-sm button-icon ${extra}`.trim(), ...rest }, icon(name))
}

// Draws controls anew. The one that had the focus keeps it, or the next one that is still there takes it.
export function keepFocus(controls, draw, options) {
  const before = [ ...controls() ]
  const at = before.indexOf(document.activeElement)
  draw()
  if (at < 0) return
  const after = [ ...controls() ], names = after.map(nameOf)
  const same = (control) => after[names.indexOf(nameOf(control))]
  ;(before.slice(at).map(same).find(Boolean) || after.at(-1))?.focus(options)
}

// A control goes by the part of the flow that it is in, if any, and by its label and its data, or else by its words.
function nameOf(control) {
  const part = control.closest("[data-next], [data-rule], [data-step]")
  const own = [ ...control.attributes ].filter(({ name }) => name === "aria-label" || name.startsWith("data-")).map(({ name, value }) => `${name}=${value}`)
  return [ ...Object.values(part?.dataset ?? {}), control.tagName, ...(own.length ? own : [ control.textContent ]) ].join(" ")
}
