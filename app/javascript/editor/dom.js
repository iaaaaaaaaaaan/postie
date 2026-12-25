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

// The icons, states, alerts and code blocks of the pages, from a <template> the page renders, so both draw the same ones.
let parts = null
export function useParts(template) {
  parts = template
}

const part = (selector) => parts.content.querySelector(selector).cloneNode(true)

export function icon(name, label) {
  return named(part(`[data-icon="${name}"] > svg`), label)
}

function named(svg, label) {
  if (label) {
    svg.setAttribute("role", "img")
    svg.setAttribute("aria-label", label)
    svg.removeAttribute("aria-hidden")
  }
  return svg
}

// ui_status, with words of its own or those that the state has.
export function badge(name, words) {
  const element = part(`[data-status="${name}"] > .badge`)
  if (words) element.lastChild.textContent = words
  return element
}

// ui_mark, where there is only room for the icon of a state.
export function mark(name, words) {
  const element = part(`[data-status="${name}"] > .mark`)
  named(element.firstChild, words)
  return element
}

// Words for while something runs. Those from before keep their room, so that nothing below moves.
export const meanwhile = (words, insteadOf) => h("span", { class: "meanwhile" }, h("span", { text: words }), h("span", { "aria-hidden": "true", text: insteadOf }))

// What went wrong, in a sentence, as an error of a form looks. It stands in a .field-error.
export const fault = (words) => [ icon("x_circle"), h("span", { text: words }) ]

// ui_warning.
export const warning = (words) => h("span", { class: "warning tone-warning" }, icon("alert"), h("span", { text: words }))

export function tag(words) {
  return h("span", { class: "tag", text: words })
}

// ui/alert, with its body in one paragraph and the details after it.
export function alert(tone, title, body, ...details) {
  const element = part(`[data-alert="${tone}"] > .alert`)
  element.querySelector(".alert-title").textContent = title
  element.lastElementChild.append(...[ body && h("p", { class: "alert-body" }, body), ...details ].filter(Boolean))
  return element
}

// ui/code_block.
export function codeBlock(title, code) {
  const element = part(".code-block")
  element.querySelector("figcaption").prepend(title)
  element.querySelector("code").textContent = code
  return element
}

// The buttons of UiHelper, in the small size that everything in the editor has. The template has the icons that each may have.
function iconFor(component, name) {
  if (!parts.dataset[component].split(" ").includes(name)) throw new Error(`${component} has no icon ${name}`)
  return icon(name)
}

export function button(label, { icon: name, variant = "secondary", class: extra = "", ...rest } = {}) {
  return h("button", { type: "button", class: `button button-${variant} button-sm ${extra}`.trim(), ...rest }, name && iconFor("button", name), h("span", { text: label }))
}

export function iconButton(name, label, { variant = "ghost", class: extra = "", ...rest } = {}) {
  return h("button", { type: "button", "aria-label": label, title: label, class: `button button-icon button-${variant} button-sm ${extra}`.trim(), ...rest }, iconFor("iconButton", name))
}

// One of a few, as ui/tabs looks, with what each one stands for and its name. A press calls `choose` with the first.
export function tabs(attributes, options, chosen, choose) {
  return h("div", { class: "tabs tabs-sm", role: "group", ...attributes }, options.map(([ value, name ]) =>
    h("button", { type: "button", class: "tab", "data-tab": value, "aria-pressed": String(value === chosen), onclick: () => choose(value), text: name })))
}

// What stands in the box that ui_popover draws, beside notes, labels, lines and fields.
export const menuHead = (...parts) => h("div", { class: "menu-head" }, ...parts)

export const menuRow = (attributes, ...parts) => h("button", { type: "button", class: "menu-item", ...attributes }, ...parts)

// The fields of UiFormBuilder, in the small size that a flow and a menu have.
export function textField({ class: extra = "", ...attributes }) {
  return h("input", { type: "text", spellcheck: "false", class: `input input-sm ${extra}`.trim(), ...attributes })
}

export function selectField(attributes, ...options) {
  return h("span", { class: "select" }, h("select", { class: "input input-sm", ...attributes }, ...options), icon("chevron_down"))
}

// Puts these after an element in place of all that is there, so the element keeps its focus and an open list.
export function after(element, ...children) {
  while (element.nextSibling) element.nextSibling.remove()
  element.after(...children)
}

// Draws controls anew. The one that had the focus keeps it, or the next one that is still there takes it.
export function keepFocus(controls, draw, options) {
  const shown = () => [ ...controls() ].filter((control) => control.checkVisibility()).map((control) => [ nameOf(control), control ])
  const before = shown()
  const at = before.findIndex(([ , control ]) => control === document.activeElement)
  draw()
  if (at < 0) return
  const now = shown(), names = now.map(([ name ]) => name)
  const same = ([ name ]) => now[names.indexOf(name)]
  ;(before.slice(at).map(same).find(Boolean) || now.at(-1))?.[1].focus(options)
}

// A control goes by the part of the flow that it is in, if any, and by its label and its data, or else by its words.
function nameOf(control) {
  const part = control.closest("[data-next], [data-rule], [data-step]")
  const own = [ ...control.attributes ].filter(({ name }) => name === "aria-label" || name.startsWith("data-")).map(({ name, value }) => `${name}=${value}`)
  return [ ...Object.values(part?.dataset ?? {}), control.tagName, ...(own.length ? own : [ control.textContent ]) ].join(" ")
}
