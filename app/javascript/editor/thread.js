// "Same thread when": the value that makes a message a follow-up of an earlier one. It is for the whole
// transform, since each message of a thread can come from another Send.
import { h, selectField } from "editor/dom"
import { fieldsOf, kindOf, shortPath } from "editor/model"

const ID = /(^|[_-])(number|id|iid|key|ref)$|[a-z]Id$/
const LONGEST = 80 // characters. A longer value is a text, not a name for a thread.

export class ThreadSetting {
  constructor(editor) {
    this.editor = editor
    const field = selectField({ id: "thread-value", "aria-describedby": "thread-help", onchange: () => { this.editor.state.thread = this.select.value; this.editor.changed() } })
    this.select = field.querySelector("select")
    this.choice = h("div", { class: "flow-thread-choice" }, h("label", { class: "flow-field-label", for: "thread-value", text: "Same thread when" }), field)
    this.help = h("p", { class: "editor-muted", id: "thread-help" })
    this.element = h("div", { class: "flow-thread" }, this.choice, this.help)
  }

  // The parts stay in the page, so the select keeps its focus when its own change draws it again.
  render() {
    const { destination: { threads }, state: { thread } } = this.editor
    this.element.hidden = !threads
    if (!threads) return
    this.choice.hidden = Boolean(threads.cannot)
    this.help.textContent = threads.cannot || (thread ? threads.by : "")
    if (!threads.cannot) this.select.replaceChildren(...this.options(thread))
  }

  options(thread) {
    const input = this.editor.selectedEvent()
    const fields = input ? [ ...fieldsOf(input.body, "body"), ...fieldsOf(input.headers, "headers") ]
      .filter(({ value }) => [ "text", "number" ].includes(kindOf(value)) && value !== "" && String(value).length <= LONGEST) : []
    const isId = ({ path }) => ID.test(path.split(".").at(-1))
    const option = ({ path, value }) => h("option", { value: path, selected: path === thread, text: `${shortPath(path)} matches (${value === undefined ? "no value" : value} here)` })
    const group = (label, list) => list.length > 0 && h("optgroup", { label }, list.map(option))
    return [
      h("option", { value: "", selected: !thread, text: "Never: each event on its own" }),
      thread && !fields.some(({ path }) => path === thread) && option({ path: thread }),
      group("Numbers and IDs", fields.filter(isId)),
      group("Other fields", fields.filter((field) => !isId(field)))
    ].filter(Boolean)
  }
}
