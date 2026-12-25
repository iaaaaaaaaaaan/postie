// The earlier messages of a connection, in the list that the page brings, and the drafts that gave way to another one.
// "Use this version" puts a version into the editor as a draft, so the preview and the recent events show what it does
// before anyone saves it. What was there before comes back with "Back to your draft".
export class History {
  constructor(editor, element, { kept = [], known = [] } = {}) {
    this.editor = editor
    this.element = element
    this.back = element.querySelector("[data-back]")
    this.kept = kept // what the editor held, the last one at the end
    this.known = known // the draft that each version made here, the last one first
    // The pane scrolls by itself, so the versions would open below its edge. The first of them can come later.
    element.addEventListener("toggle", ({ target }) => target.open && target.scrollIntoView({ block: "nearest" }), { capture: true })
    if (this.saved && !known.length) this.remember(element, editor.draftOf(this.saved))
  }

  // What the connection is now, with the source that it listens to. A new one is nothing yet.
  get saved() {
    return JSON.parse(this.element.dataset.saved ?? "null")
  }

  // The page brings the versions that others save meanwhile.
  get rows() {
    return [ ...this.element.querySelectorAll("[data-version]") ]
  }

  // The version that the draft still is.
  get used() {
    const draft = this.editor.draft()
    return this.known.find((one) => one.draft === draft)
  }

  remember(row, draft = this.editor.draft()) {
    const version = row?.dataset.version
    this.known = [ { version, draft }, ...this.known.filter((one) => one.version !== version) ]
  }

  render() {
    const version = this.used?.version
    this.element.toggleAttribute("data-tried", this.known.length > 1)
    for (const row of this.rows) {
      row.toggleAttribute("data-used", row.dataset.version === version)
      row.querySelector("[data-made-for]").hidden = row.dataset.kind === this.editor.kind
    }
    this.back.hidden = !this.kept.length
    this.back.querySelector("p").textContent = this.kept.length > 1 ? `${this.kept.length} earlier drafts are still here.` : "What you had before is still here."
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
    if (this.unsaved) this.keep()
    const lost = editor.use(version)
    this.remember(row)
    this.changed(row)
    editor.focusTransform()
    editor.notice(this.words(version, row.dataset.title, lost))
  }

  // The message above can be longer or shorter now. What was pressed stays where it is, as far as the pane scrolls.
  changed(pressed) {
    const place = () => pressed.getBoundingClientRect().top, before = place()
    this.editor.changed({ rerender: true })
    this.element.closest(".editor-scroll").scrollTop += place() - before
  }

  words({ kind, transform }, title, lost) {
    const { editor } = this
    const changes = transform.mode === "javascript" ? "Its code may have to return something else here."
      : lost.length ? `${editor.destination.title} has no ${lost.join(" and no ")}, so the draft goes without.` : `The draft has what ${editor.destination.title} can take of it.`
    return `${kind === editor.kind ? "This version is now the draft." : `This version was made for ${title}. ${changes}`} The connection changes when you save.`
  }

  // Whether the draft is what the connection has now.
  get isSaved() {
    return this.used?.version === this.element.dataset.version
  }

  // Whether the editor has anything that no version has.
  get unsaved() {
    return !this.used || this.editor.hidesCode
  }

  keep(work = this.editor.work()) {
    this.kept.push(work)
    return work
  }

  // For work that an undo brought back.
  drop(work) {
    this.kept = this.kept.filter((one) => one !== work)
  }

  // The drafts take turns, so that none of them is lost.
  restore() {
    const { editor } = this, work = this.kept.pop()
    if (this.unsaved) this.kept.unshift(editor.work())
    editor.resume(work)
    this.changed(this.element)
    editor.focusTransform()
    editor.notice("Your draft is back.", { shows: true })
  }
}
