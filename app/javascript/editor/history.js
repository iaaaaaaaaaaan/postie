// The earlier messages of a connection, in the list that the page brings. "Use this version" puts one into the editor
// as a draft, so the preview and the recent events show what it does before anyone saves it.
import { h } from "editor/dom"

export class History {
  constructor(editor, element) {
    this.editor = editor
    this.element = element || h("div", { hidden: true }) // a new connection has none
    this.rows = [ ...this.element.querySelectorAll("[data-version]") ]
    this.back = this.element.querySelector("[data-back]")
    this.before = null // what a version replaced, when nothing else keeps it
    if (this.rows.length && "saved" in this.element.dataset) this.remember(this.rows[0])
    for (const row of this.rows) row.querySelector("button").addEventListener("click", () => this.use(row))
    this.back?.querySelector("button").addEventListener("click", () => this.restore())
  }

  // The version that the draft still is.
  get used() {
    return this.inDraft?.draft === this.editor.draft() ? this.inDraft.row : null
  }

  remember(row) {
    this.inDraft = { row, draft: this.editor.draft() }
  }

  render() {
    const { used } = this
    for (const row of this.rows) {
      row.querySelector("[data-in-draft]")?.toggleAttribute("hidden", row !== used) // the saved one does not say it
      row.querySelector("button").hidden = row === used
      row.querySelector("[data-made-for]").hidden = row.dataset.kind === this.editor.kind
    }
    if (this.back) this.back.hidden = !this.before
  }

  async use(row) {
    let version
    try {
      const response = await fetch(row.dataset.version, { headers: { accept: "application/json" } })
      if (!response.ok) throw new Error(response.statusText)
      version = await response.json()
    } catch {
      return this.editor.notice("postie could not load this version. Try again.")
    }
    const { editor } = this
    if (!this.used) this.before = { kind: editor.kind, transform: JSON.parse(editor.draft()) }
    const lost = editor.use(version)
    this.remember(row)
    editor.changed({ rerender: true })
    editor.focusTransform()
    editor.notice(this.words(version, row.dataset.title, lost))
  }

  words({ kind, transform }, title, lost) {
    const { editor } = this
    const changes = transform.mode === "javascript" ? "Its code may have to return something else here."
      : lost.length ? `${editor.destination.title} has no ${lost.join(" and no ")}, so the draft goes without.` : `The draft has what ${editor.destination.title} can take of it.`
    return `${kind === editor.kind ? "This version is now the draft." : `This version was made for ${title}. ${changes}`} The connection changes when you save.`
  }

  restore() {
    const { editor, before } = this
    this.before = null
    editor.use(before)
    editor.changed({ rerender: true })
    editor.focusTransform()
  }
}
