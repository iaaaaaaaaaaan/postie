// The Transform pane as JavaScript. The server runs the code, since the page lets no text run as code.
import { h, button, fault } from "editor/dom"

export class CodePane {
  constructor(editor, element) {
    this.editor = editor
    this.element = element
  }

  render() {
    const { state, destination } = this.editor
    const word = (text) => h("code", { text })
    this.input = h("textarea", { class: "input input-code code-input", id: "code-input", "aria-describedby": "code-help", spellcheck: "false", autocapitalize: "off", autocomplete: "off",
      oninput: () => this.typed(), onkeydown: (e) => this.indent(e), onblur: () => { this.leaving = false } })
    this.input.value = state.code
    this.error = h("p", { class: "field-error field-error-over code-error", role: "status" })
    this.element.replaceChildren(
      this.editor.transformHeader(),
      h("div", { class: "editor-scroll code", tabindex: "0", role: "region", "aria-label": "Code" },
        state.converted && h("p", { class: "note code-note" }, "This flow became code. The conversion goes one way. ", button("Back to the flow", { onclick: () => this.editor.useMode("visual") })),
        h("label", { class: "visually-hidden", for: "code-input", text: "JavaScript" }),
        h("div", { class: "code-field" }, this.input, this.error),
        h("p", { class: "note", id: "code-help" },
          "A function body. Return an object such as ", word(destination.words.returns), " to send, or ", word("null"), " to skip. You have ",
          [ "body", "headers", "event", "source", ...destination.calls ].flatMap((name, k) => [ k ? ", " : "", word(name) ]),
          ". Drop a field from Input to insert its path. Tab indents, and Escape then Tab leaves the code."),
        this.editor.thread.element, this.editor.history.element))
    this.paint()
    this.editor.popover.follow(this.element)
  }

  // What the code does with the selected event is in Output. Here is only why it failed.
  paint() {
    const result = this.editor.state.results[this.editor.state.selected]
    const message = result && result.status === "error" ? result.message : ""
    if (this.error.textContent === message) return
    this.error.replaceChildren(...(message ? fault(message) : []))
    this.error.title = message
  }

  // A notice floats over the first lines, and whoever types there has read it.
  typed() {
    this.editor.notice("")
    this.editor.state.code = this.input.value
    this.editor.changed()
  }

  // The browser's own insertion keeps its undo.
  indent(event) {
    if (event.key === "Escape") this.leaving = true
    else if (event.key !== "Tab") this.leaving = false
    else if (!this.leaving && !event.shiftKey) {
      event.preventDefault()
      document.execCommand("insertText", false, "  ")
    }
  }

  link() {}
  markPath() {}
}
